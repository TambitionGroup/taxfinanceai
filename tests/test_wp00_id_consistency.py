"""WP-00 requirement ID consistency check (FSD 1.0 FU-13, FU-14; REL-005): every cited ID exists in the register,
the R1 trace file is current, and PRE_DEPLOYMENT needs code and test references for every row of the release.
Synthetic repositories in tmp_path for the negative cases; no database."""
import shutil
import subprocess
import sys
from pathlib import Path

import pytest

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "tools"))
import id_consistency as idc  # noqa: E402

pytestmark = pytest.mark.req("REL-005")


def repo(tmp_path, files):
    """A synthetic repository with the real register and RTM and the given files."""
    for rel in (idc.REGISTER, idc.RTM):
        (tmp_path / rel).parent.mkdir(parents=True, exist_ok=True)
        shutil.copy(ROOT / rel, tmp_path / rel)
    for rel, text in files.items():
        (tmp_path / rel).parent.mkdir(parents=True, exist_ok=True)
        (tmp_path / rel).write_text(text)
    subprocess.run(["git", "init", "-q", str(tmp_path)], check=True)
    return tmp_path


def test_every_cited_id_exists_and_the_trace_file_is_current():
    res = idc.scan(ROOT)
    assert res["unknown"] == []
    text = idc.render_trace(ROOT, res)
    assert (ROOT / idc.TRACE).read_text(encoding="utf-8") == text, "run tools/id_consistency.py --write"
    assert idc.pre_deployment_gaps(text, "R1a", "WP-00") == []  # every WP-00 row has code and tests
    out = subprocess.run([sys.executable, str(ROOT / "tools/id_consistency.py")], capture_output=True, text=True)
    assert out.returncode == 0 and out.stdout.strip().endswith("ID_CONSISTENCY PASS"), out.stdout


# Unknown ids are assembled at run time, so that the scan of this file itself does not report them.
OPS_U, CORE_U, SET_U, UI_U = ("-".join(p) for p in (("OPS", "999"), ("CORE", "999"), ("SET", "777"), ("UI", "999")))


@pytest.mark.parametrize("files, message", [
    ({"tests/test_x.py": f'import pytest\n\n@pytest.mark.req("{OPS_U}")\ndef test_x():\n    pass\n'},
     f"tests/test_x.py::test_x: unknown requirement ID {OPS_U} in a req marker"),
    ({"tests/test_x.py": 'import pytest\n\n@pytest.mark.req("NOPE-1")\ndef test_x():\n    pass\n'},
     "unknown requirement ID NOPE-1 in a req marker"),
    ({"tests/test_x.py": f'import pytest\npytestmark = pytest.mark.req("{CORE_U}")\n\ndef test_x():\n    pass\n'},
     f"tests/test_x.py::test_x: unknown requirement ID {CORE_U} in a req marker"),
    ({"tests/test_x.py": "def test_ops_999_is_not_in_the_register():\n    pass\n"},
     f"tests/test_x.py::test_ops_999_is_not_in_the_register: unknown requirement ID {OPS_U} in the test name"),
    ({"tenancy/x.py": f"# implements {SET_U}\n"}, f"tenancy/x.py: unknown requirement ID {SET_U}"),
    ({"worker/test/x.test.mjs": f"test('{UI_U}: a page', () => {{}});\n"},
     f"worker/test/x.test.mjs: unknown requirement ID {UI_U}"),
])
def test_an_unknown_requirement_id_fails_the_check(tmp_path, files, message):
    res = idc.scan(repo(tmp_path, files))
    assert any(message in u for u in res["unknown"]), res["unknown"]


def test_known_ids_give_code_and_test_references(tmp_path):
    root = repo(tmp_path, {
        "tenancy/x.py": "# implements OPS-013 and REL-005\n",
        "tests/test_x.py": 'import pytest\n\n@pytest.mark.req("OPS-013")\ndef test_view():\n    pass\n\n'
                           "def test_ops_013_named():\n    pass\n",
        "worker/test/x.test.mjs": "test('REL-005: synthetic', () => {});\n",
        "docs/x.md": f"{OPS_U} in a document is not scanned\n",
    })
    res = idc.scan(root)
    assert res["unknown"] == []
    assert res["code"]["OPS-013"] == {"tenancy/x.py"} and res["test"]["OPS-013"] == {"tests/test_x.py::test_view"}
    assert res["test"]["REL-005"] == {"worker/test/x.test.mjs"}
    gaps = idc.pre_deployment_gaps(idc.render_trace(root, res), "R1a", "WP-00")
    assert "OPS-013 (WP-00): no Code_Ref and no Test_Ref" not in gaps and not any(g.startswith("OPS-013") for g in gaps)
    assert not any(g.startswith("REL-005") for g in gaps)
    assert "OPS-002 (WP-00): no Code_Ref and no Test_Ref" in gaps


def test_pre_deployment_requires_references_for_every_row_of_the_release():
    text = idc.render_trace(ROOT, idc.scan(ROOT))
    assert idc.pre_deployment_gaps(text, "R1a") == []  # every R1a packet is built (WP-03 increment G)
    gaps = idc.pre_deployment_gaps(text, "R1b")
    assert gaps and all("R1a" not in g for g in gaps)  # the R1b packets are not built yet
    out = subprocess.run([sys.executable, str(ROOT / "tools/id_consistency.py"), "--pre-deployment", "R1b"],
                         capture_output=True, text=True)
    assert out.returncode == 1 and "PRE_DEPLOYMENT: " in out.stdout and out.stdout.strip().endswith("FAIL")


HEAD = "Requirement_ID,Approved_Release,Delivery_Release,Work_Packet,FSD_Unit,Coverage,Acceptance_Criterion,Acceptance_Scenarios\n"


def test_a_requirement_brought_forward_by_a_later_decision_is_traced_under_its_packet(tmp_path):
    root = repo(tmp_path, {idc.SUPPLEMENT: HEAD + "CLS-003,R2,R1b,WP-12/WP-16,FU-36,PART,Synthetic criterion,AT-073\n",
                           "banking/x.sql": "-- CLS-003\n"})
    text = idc.render_trace(root, idc.scan(root))
    assert text.splitlines()[-1] == "CLS-003,R1b,WP-12/WP-16,banking/x.sql,"
    assert idc.pre_deployment_gaps(text, "R1b", "WP-12") == ["CLS-003 (WP-12/WP-16): no Test_Ref"]


@pytest.mark.parametrize("row", [f"{OPS_U},R1a,R1b,WP-12,FU-36,PART,Synthetic criterion,AT-073",
                                 "CLS-003,R2,R9,WP-12,FU-36,PART,Synthetic criterion,AT-073",
                                 "CLS-003,R2,R1b,,FU-36,PART,Synthetic criterion,AT-073",
                                 "CLS-003,R2,R1b,WP-12,FU-36,PART,,AT-073"])
def test_a_row_without_its_requirement_release_packet_or_criterion_stops_the_check(tmp_path, row):
    root = repo(tmp_path, {idc.SUPPLEMENT: HEAD + row + "\n"})
    with pytest.raises(SystemExit):
        idc.render_trace(root, idc.scan(root))


def test_every_row_of_a_built_packet_of_the_supplement_has_code_and_tests():
    text = idc.render_trace(ROOT, idc.scan(ROOT))
    assert [g for wp in ("WP-12", "WP-14", "WP-13", "WP-17", "WP-18", "WP-11") for g in idc.pre_deployment_gaps(text, "R1b", wp)] == []
