"""WP-07: the contract of every tool is one text in three places: the database, contracts/tools/*.json and the Worker (NFR-019, FU-22)."""
import json
import shutil

import pytest

from .conftest import super_sql
from tools.build_contracts import FOLDER, ROOT, SQL, WORKER, differences, files


@pytest.mark.req("NFR-019")
def test_the_contract_files_are_those_of_the_database(bootstrapped):
    rows = super_sql(SQL)
    assert differences(rows) == [], "run tools/build_contracts.py"
    assert len(rows) == len(list((ROOT / FOLDER).glob("*.json"))) > 150


@pytest.mark.req("NFR-019")
def test_one_changed_argument_is_found_in_every_place(bootstrapped, tmp_path):
    rows = super_sql(SQL)
    shutil.copytree(ROOT / FOLDER, tmp_path / FOLDER)
    (tmp_path / WORKER).parent.mkdir(parents=True)
    shutil.copy(ROOT / WORKER, tmp_path / WORKER)
    assert differences(rows, tmp_path) == []
    changed = [(n, d, r, {**s, "properties": {**s["properties"], "output": {"type": "array", "items": {"type": "object"}}}} if n == "task_checkpoint" else s) for n, d, r, s in rows]
    assert differences(changed, tmp_path) == [(f"{FOLDER}/task_checkpoint.json", "changed"), (WORKER, "changed")]
    assert differences([r for r in rows if r[0] != "skill_test"], tmp_path)[0] == (f"{FOLDER}/skill_test.json", "left over")
    one = tmp_path / FOLDER / "worklist.json"
    one.write_text(one.read_text().replace('"worklist"', '"work_list"'))
    assert differences(rows, tmp_path) == [(f"{FOLDER}/worklist.json", "changed")]


def test_the_contracts_hold_what_the_input_needs(bootstrapped):
    docs = {n: json.loads(t) for n, t in ((p.split("/")[-1][:-5], t) for p, t in files(super_sql(SQL)).items() if p.endswith(".json"))}
    assert docs["task_checkpoint"]["required"] == ["company_id"] and docs["task_checkpoint"]["additionalProperties"] is False
    assert "required" not in docs["company_list"] and docs["instructions_get"]["x-read-only"] is True
    # what the database takes as a number or a list is published as one: an AI host sends what the contract says (go-live 1, first correction)
    kinds = {(n, a): d["properties"][a].get("type") for n, d in docs.items() for a in ("fiscal_year", "after_line") if a in d["properties"]}
    assert len(kinds) > 30 and {k: t for k, t in kinds.items() if t != "integer"} == {}
    assert docs["inbox_decide"]["properties"]["files"]["type"] == "array"
