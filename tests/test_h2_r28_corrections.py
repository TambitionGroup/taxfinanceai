"""REV-028 corrections (TFAI-MVP-REV-CHATGPT-028): regression cases for the residual failure of H2I-B04 (a header
row with a non-empty extra cell in any position, framed or unframed pipe rows and tab rows, beside a valid row),
traced with ``@finding``, and advice H2O-N01 (READ UNCOMMITTED in the isolation contract of the MCP entry step).
Synthetic data only."""
import json

import psycopg
import pytest

from operations import admission

from . import test_h2_i5_admission as i5
from . import test_h2_r22_corrections as r22
from .conftest import app_dsn
from .mcp import cred_of
from .test_h2_i5_admission import REPO, FakeGitHub
from .test_h2_r22_corrections import binding
from .test_h2_r23_corrections import d16
from .test_h2_r24_corrections import proof
from .test_h2_r26_corrections import nonce_seen

FINDINGS = ["H2I-B04"]
fx, reviews = r22.fx, r22.reviews
TRACE = {}


def finding(*ids):
    def mark(fn):
        for i in ids:
            assert i in FINDINGS, i
            TRACE.setdefault(i, []).append(fn.__name__)
        return fn
    return mark


# a conflicting row added right after the valid row of its label, in each table format and cell position
EXTRA = {
    "UNFRAMED_LEAD_VERDICT": ("Verdict", "Extra | Verdict | REQUEST_CHANGES |"),
    "UNFRAMED_LEAD_VERDICT_BARE": ("Verdict", "Extra | Verdict | REQUEST_CHANGES"),
    "UNFRAMED_LEAD_COMMIT": ("Commit reviewed", "Extra | Commit reviewed | `{c0}`"),
    "FRAMED_LEAD_VERDICT": ("Verdict", "| Extra | Verdict | REQUEST_CHANGES |"),
    "FRAMED_INTERIOR_VERDICT": ("Verdict", "| Verdict | Extra | REQUEST_CHANGES |"),
    "FRAMED_TRAIL_VERDICT": ("Verdict", "| Verdict | REQUEST_CHANGES | Extra |"),
    "FRAMED_LEAD_COMMIT": ("Commit reviewed", "| Extra | Commit reviewed | `{c0}` |"),
    "TAB_LEAD_VERDICT": ("Verdict", "Extra\tVerdict\tREQUEST_CHANGES"),
    "TAB_INTERIOR_VERDICT": ("Verdict", "Verdict\tExtra\tREQUEST_CHANGES"),
    "TAB_TRAIL_VERDICT": ("Verdict", "Verdict\tREQUEST_CHANGES\tExtra"),
    "TAB_TRAIL_COMMIT": ("Commit reviewed", "Commit reviewed\t{c0}\tExtra"),
}


@pytest.fixture()
def strict(reviews):
    rv = reviews
    c0, c1 = rv["c0"], rv["c1"]
    ok = d16("TFAI-REV-SYN-070", c1, "| H2-B05 | CLOSED |\n")
    rows = {"Verdict": "| Verdict | APPROVE |\n", "Commit reviewed": f"| Commit reviewed | `{c1}` |\n"}
    bodies = {"P": d16("TFAI-REV-SYN-070", c1, "| H2-B05 | CLOSED |\n", "REQUEST_CHANGES"),
              "PROSE": ok.replace("| Field | Value |", "See the Verdict | and the Commit reviewed rows below.\n\n"
                                                        "| Field | Value |")}
    for k, (label, extra) in EXTRA.items():
        bodies[k] = ok.replace(rows[label], rows[label] + extra.format(c0=c0) + "\n")
    recs = {}
    for i, (k, b) in enumerate(bodies.items()):
        rid = f"TFAI-REV-SYN-{70 + i:03d}"
        recs[k] = (rid, 400 + 2 * i, b.replace("TFAI-REV-SYN-070", rid))
    c3 = i5.commit_files(rv["repo"], {f"docs/reviews/independent/{rid}.md": i5.stored(body)
                                      for rid, _, body in recs.values()}, "REV-028 header records")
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


@finding("H2I-B04")
@pytest.mark.parametrize("final", sorted(EXTRA))
def test_a_conflicting_header_row_with_a_nonempty_extra_cell_is_refused_beside_a_valid_row(strict, final):
    label = EXTRA[final][0]
    with pytest.raises(admission.AdmissionRefused) as e:
        admission.check_reviews(strict["repo"], strict["lst"]("P", final), strict["c3"], strict["gh"])
    assert f"{strict['recs'][final][0]}: more than one '{label}' row" in str(e.value), str(e.value)


@finding("H2I-B04")
def test_a_sentence_with_a_pipe_that_names_the_labels_is_not_a_header(strict):
    sq = strict
    records, findings = admission.check_reviews(sq["repo"], sq["lst"]("P", "PROSE"), sq["c3"], sq["gh"])
    assert records[-1]["id"] == sq["recs"]["PROSE"][0] and findings["H2-B05"] == "CLOSED"


@finding("H2I-B04")
def test_the_real_records_rev022_to_rev028_parse_and_link_with_their_open_findings():
    _, body = admission.stored_body(i5.settings.BASE_DIR, "HEAD", "TFAI-MVP-REV-CHATGPT-028")
    disp, conflicts, malformed, duplicates = admission.dispositions(body)
    assert (conflicts, malformed, duplicates) == (set(), set(), set())
    assert admission.verdict(body) == "REQUEST_CHANGES"
    assert {f: disp[f] for f in ("H2I-B04", "H2I-B07", "H2M-B01", "H2R3-B05")} == {
        "H2I-B04": "PARTIALLY_CLOSED", "H2I-B07": "CLOSED", "H2M-B01": "CLOSED", "H2R3-B05": "OPEN"}
    root, store, lst, gh = i5.real_reviews(28)
    with pytest.raises(admission.AdmissionRefused) as e:
        admission.check_reviews(root, lst, store, gh)
    assert str(e.value).split("; ") == (
        [f"TFAI-MVP-REV-CHATGPT-0{n}: required by D-15 but missing from the required-review list" for n in (14, 15, 16)]
        + [f"TFAI-MVP-REV-CHATGPT-028: the final review does not dispose of outstanding {f}"
           for f in ("H2I-B04", "H2R3-B05")]
        + ["H2I-B04: latest disposition PARTIALLY_CLOSED", "H2R3-B05: latest disposition OPEN",
           "TFAI-MVP-REV-CHATGPT-028: the implementation review must be the last record and its verdict APPROVE "
           "(verdict REQUEST_CHANGES)"])


# ---------------------------------------------------------------- H2O-N01 READ UNCOMMITTED
def test_the_entry_step_also_refuses_read_uncommitted(fx):
    cred = {**cred_of(fx["owner"]), "client_id": "claude-client"}
    prf = proof(cred, "company_list", "claude-client")
    with psycopg.connect(app_dsn()) as tool:
        tool.isolation_level = psycopg.IsolationLevel.READ_UNCOMMITTED
        res = tool.execute("SELECT tfai_api_call_bound(%s::jsonb, 'company_list', %s::jsonb, '{}'::jsonb, %s::jsonb)",
                           [json.dumps(binding()), json.dumps(cred), json.dumps(prf)]).fetchone()[0]
    assert res == {"ok": False, "code": "E-CHANNEL-ISOLATION"} and not nonce_seen(prf)


# ---------------------------------------------------------------- traceability
def test_every_rev028_finding_has_regression_cases():
    missing = [f for f in FINDINGS if f not in TRACE]
    assert not missing, f"no regression case for {missing}"
