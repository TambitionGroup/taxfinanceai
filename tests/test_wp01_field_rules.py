"""WP-01 field rules (FSD 1.0 FU-27; UI-017, R1a part; SET-004 negatives; GATE-006 unknown parameter).

One rule file is generated from the field rule table; K3 loads it and the Worker bundles it. The shared vectors
(tests/data/wp01_field_vectors.json) are checked here against K3 and in worker/test against the view's check, so both
tiers give the same answer. Synthetic data only."""
import json
import subprocess
import sys
from pathlib import Path

import psycopg
import pytest

from .conftest import app_dsn, super_sql

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "tools"))
import field_rules as gen  # noqa: E402

VECTORS = json.loads((ROOT / "tests" / "data" / "wp01_field_vectors.json").read_text(encoding="utf-8"))["vectors"]


def rule_file():
    return json.loads((ROOT / gen.RULE_FILE).read_text(encoding="utf-8"))


@pytest.mark.req("UI-017")
def test_the_rule_file_is_generated_from_the_table_and_up_to_date():
    res = subprocess.run([sys.executable, str(ROOT / "tools" / "field_rules.py"), "--check"], capture_output=True,
                         text=True)
    assert res.returncode == 0, res.stdout + res.stderr
    doc = rule_file()
    assert doc["schema"] == "tfai-field-rules/1" and doc["release"] == "R1a"
    import csv
    import hashlib
    raw = (ROOT / gen.TABLE).read_bytes()
    assert doc["table_sha256"] == hashlib.sha256(raw).hexdigest()
    rows = list(csv.DictReader(raw.decode("utf-8").splitlines()))
    # FU-27 item 6: the R1a file holds exactly the R1a rows; later rows are reserved
    assert set(doc["rules"]) == {r["Rule_ID"] for r in rows if r["Release"] == "R1a"}
    assert not {r["Rule_ID"] for r in rows if r["Release"] != "R1a"} & set(doc["rules"])
    for r in rows:
        if r["Release"] == "R1a":
            assert doc["rules"][r["Rule_ID"]]["message"] == r["Error_Message"]


@pytest.mark.req("UI-017")
def test_a_table_change_without_regeneration_fails_the_check(tmp_path):
    (tmp_path / "docs" / "design").mkdir(parents=True)
    src = (ROOT / gen.TABLE).read_text(encoding="utf-8")
    (tmp_path / gen.TABLE).write_text(src.replace("Exactly 9 digits", "Exactly 9 digits (edited)"), encoding="utf-8")
    rule, _ = gen.build(tmp_path)
    assert rule != (ROOT / gen.RULE_FILE).read_text(encoding="utf-8")  # the table hash changed: --check would fail
    # an R1a row without a machine form stops the generator
    (tmp_path / gen.TABLE).write_text(src + "F-199,S02 Company profile,Synthetic,Text,No,—,1–2,—,—,x,CHECK,—,"
                                            "PROPOSED,R1a\n", encoding="utf-8")
    with pytest.raises(SystemExit, match="F-199: R1a row without a machine form"):
        gen.build(tmp_path)
    # a pattern that differs from the table's own pattern stops the generator
    (tmp_path / gen.TABLE).write_text(src.replace("^RC[0-9]{4}$", "^RC[0-9]{5}$"), encoding="utf-8")
    with pytest.raises(SystemExit, match="F-014: table pattern"):
        gen.build(tmp_path)


@pytest.mark.req("UI-017")
def test_to_verify_parts_are_not_coded_and_say_so():
    rules = rule_file()["rules"]
    assert rules["F-013"]["pattern"] == "^[0-9]{9}$" and "not coded" in rules["F-013"]["verification"]
    assert "not coded" in rules["F-020"]["verification"] and rules["F-020"]["deviation"]
    assert rules["F-053"]["max_days"] == 371
    for rid, r in rules.items():
        if r["status"].startswith("TO_VERIFY"):
            assert r.get("verification"), rid


@pytest.mark.req("UI-017")
def test_k3_holds_exactly_the_rule_file():
    import hashlib
    raw = (ROOT / gen.RULE_FILE).read_bytes()
    doc = json.loads(raw)
    rows = super_sql("SELECT rule_id, spec, file_sha256, release FROM tfai_field_rule ORDER BY rule_id")
    assert {r[0]: r[1] for r in rows} == doc["rules"]
    assert {(r[2], r[3]) for r in rows} == {(hashlib.sha256(raw).hexdigest(), "R1a")}
    currencies = {r[0] for r in super_sql("SELECT code FROM tfai_currency")}  # a document can have more currencies than the books and the accounts
    assert doc["rules"]["F-023"]["values"] == doc["rules"]["F-063"]["values"] == ["CAD", "EUR", "GBP", "JPY", "USD"] and currencies > {"CAD", "EUR", "GBP", "JPY", "USD", "CNY"}


@pytest.mark.req("UI-017")
@pytest.mark.req("SET-004")
def test_k3_gives_the_expected_answer_for_every_shared_vector():
    with psycopg.connect(app_dsn()) as c:
        for rid, value, expected in VECTORS:
            got = c.execute("SELECT public.tfai_field_valid(%s, %s::jsonb)", [rid, json.dumps(value)]).fetchone()[0]
            if expected is not None:
                assert got is expected, (rid, value)
    # SET-004 negatives through the refusing function: E-FIELD-RULE with the rule ID
    with psycopg.connect(app_dsn()) as c:
        for rid, value in (("F-013", "12345678"), ("F-037", "RT001")):
            with pytest.raises(psycopg.Error) as e:
                c.execute("SELECT public.tfai_field_require(%s, %s::jsonb)", [rid, json.dumps(value)])
            assert e.value.sqlstate == "TFA01" and e.value.diag.message_primary == "E-FIELD-RULE"
            assert json.loads(e.value.diag.message_detail) == {"rule": rid}
            c.rollback()


@pytest.mark.req("UI-017")
def test_the_view_check_gives_the_same_answers(tmp_path):
    """The Worker's check (worker/src/field_check.js) on the same vectors; node is part of the Worker test setup."""
    script = tmp_path / "vectors.mjs"
    script.write_text(
        f"import {{ valid }} from {json.dumps(str(ROOT / 'worker' / 'src' / 'field_check.js'))};\n"
        f"const V = {json.dumps(VECTORS)};\n"
        "const bad = V.filter(([r, v, e]) => valid(r, v) !== (e === null ? true : e));\n"
        "console.log(JSON.stringify(bad)); process.exit(bad.length ? 1 : 0);\n", encoding="utf-8")
    res = subprocess.run(["node", str(script)], capture_output=True, text=True)
    assert res.returncode == 0, res.stdout + res.stderr
