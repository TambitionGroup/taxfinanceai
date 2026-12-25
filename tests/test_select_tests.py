"""TFAI-DEC-DEVOPS-004: the choice of the quick run (tools/select_tests.py), on a small synthetic repository."""
import importlib.util
import subprocess
from pathlib import Path

import pytest

ROOT = Path(__file__).resolve().parent.parent
spec = importlib.util.spec_from_file_location("select_tests", ROOT / "tools" / "select_tests.py")
st = importlib.util.module_from_spec(spec)
spec.loader.exec_module(st)

SQL = """CREATE OR REPLACE FUNCTION public.tfai_lamp_do(p jsonb) RETURNS jsonb AS $$
  SELECT 1;
$$ LANGUAGE sql;
CREATE FUNCTION tfai_chair_do(p jsonb) RETURNS jsonb AS $$
  SELECT 2;
$$ LANGUAGE sql;
"""
FILES = {
    "banking/sql/furniture.sql": SQL,
    "contracts/tools/table.json": "{}\n",
    "worker/src/desk_view.js": "export const a = 1;\n",
    "worker/test/desk.test.mjs": 'import { a } from "../src/desk_view.js";\n',
    "docs/note.md": "one\n",
    "tests/helper.py": "X = 1\n",
    "tests/test_static_inventory.py": "# guard\n",
    "tests/test_lamp.py": 'ok(u, "lamp")\n',
    "tests/test_chair.py": 'ok(u, "chair")\n',
    "tests/test_table.py": 'ok(u, "table")\n',
    "tests/test_desk_web.py": 'run_node("desk.test.mjs")\n',
    "tests/test_uses_helper.py": "from .helper import X\n",
    "tests/test_head.py": "a = 1\nHEAD = 60\nb = 2\n",
}


@pytest.fixture
def repo(tmp_path):
    for name, text in FILES.items():
        (tmp_path / name).parent.mkdir(parents=True, exist_ok=True)
        (tmp_path / name).write_text(text)
    st.git("init", "-q", root=tmp_path)
    commit(tmp_path)
    return tmp_path


def commit(repo):
    st.git("add", "-A", root=repo)
    st.git("-c", "user.name=synthetic", "-c", "user.email=s@synthetic.invalid", "-c", "commit.gpgsign=false",
           "commit", "-q", "-m", "synthetic", root=repo)
    return st.git("rev-parse", "HEAD", root=repo).strip()


def choose(repo, **kw):
    chosen, left, unnamed = st.select(st.changed_lines("HEAD", root=repo), root=repo, **kw)
    return [t.removeprefix("tests/") for t, _ in chosen], [t.removeprefix("tests/") for t, _ in left], unnamed


@pytest.mark.parametrize("path, old, new, test", [
    ("banking/sql/furniture.sql", "SELECT 2", "SELECT 3", "test_chair.py"),   # only the function around the change
    ("contracts/tools/table.json", "{}", '{"a": 1}', "test_table.py"),
    ("worker/src/desk_view.js", "= 1", "= 2", "test_desk_web.py"),            # through the Node test that imports it
    ("tests/helper.py", "X = 1", "X = 2", "test_uses_helper.py"),
    ("tests/test_lamp.py", "lamp", "lamps", "test_lamp.py"),
])
def test_a_change_brings_its_own_tests_and_the_guards(repo, path, old, new, test):
    (repo / path).write_text((repo / path).read_text().replace(old, new))
    assert choose(repo) == (["test_static_inventory.py", test], [], [])


def test_a_new_file_counts_and_a_file_without_a_test_is_reported(repo):
    (repo / "tests" / "test_new.py").write_text("x = 1\n")
    (repo / "docs" / "note.md").write_text("two\n")
    assert choose(repo) == (["test_static_inventory.py", "test_new.py"], [], ["docs/note.md"])


def test_over_the_budget_the_small_change_waits_and_is_listed(repo):
    (repo / "tests" / "test_head.py").write_text("a = 1\nHEAD = 61\nb = 2\n")
    (repo / "contracts" / "tools" / "table.json").write_text('{"a": 1}\n')
    (repo / "tests" / "test_durations.csv").write_text(
        "Test_File,Seconds\ntests/test_static_inventory.py,5\ntests/test_table.py,50\ntests/test_head.py,50\n")
    assert choose(repo, budget=60)[:2] == (["test_static_inventory.py", "test_table.py"], ["test_head.py"])
    assert choose(repo, budget=110)[:2] == (["test_static_inventory.py", "test_table.py", "test_head.py"], [])


def test_a_pushed_commit_is_read_from_git_not_from_the_working_tree(repo):
    """CI chooses for the head of the pull request while the merge result is checked out."""
    base = st.git("rev-parse", "HEAD", root=repo).strip()
    (repo / "banking/sql/furniture.sql").write_text(SQL.replace("SELECT 2", "SELECT 3"))
    head = commit(repo)
    subprocess.run(["git", "checkout", "-q", base], cwd=repo, check=True)
    chosen, _, _ = st.select(st.changed_lines(base, head, root=repo), head, root=repo)
    assert [t for t, _ in chosen] == ["tests/test_static_inventory.py", "tests/test_chair.py"]


def test_tests_named_by_hand_are_checked_before_a_run(repo):
    """TFAI-DEC-DEVOPS-006: the field of the run by hand; its text never reaches a shell unchecked."""
    assert st.named("tests/test_lamp.py::test_a,tests/test_chair.py  tests/test_chair.py", root=repo) == [
        "tests/test_chair.py", "tests/test_lamp.py::test_a"]
    for bad in ("", "tests/test_none.py", "tests/helper.py", "-k lamp", "tests/test_lamp.py;id", "tests/../x.py",
                "tests/test_lamp.py::test_a[1]"):
        with pytest.raises(ValueError, match="not a test of this commit"):
            st.named(bad, root=repo)


def test_the_guards_exist():
    assert all((ROOT / g).is_file() for g in st.GUARDS)
