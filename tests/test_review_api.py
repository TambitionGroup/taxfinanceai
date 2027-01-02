"""TFAI-DEC-DEVOPS-008: one review round by the Claude API (tools/review_api.py), with synthetic text and a stand-in for the API."""
import importlib.util
import json
import subprocess
import sys
from pathlib import Path
from types import SimpleNamespace as NS

import pytest

ROOT = Path(__file__).resolve().parent.parent
spec = importlib.util.spec_from_file_location("review_api", ROOT / "tools" / "review_api.py")
ra = importlib.util.module_from_spec(spec)
spec.loader.exec_module(ra)

REPO, A, B = "Example/repo", "a" * 40, "b" * 40
USAGE = NS(input_tokens=10, cache_creation_input_tokens=None, cache_read_input_tokens=5, output_tokens=7)


def req(**more):
    return {"pr": 5, "commit": A, "round": 1, "since": "", "findings": "", "brief": "", "mode": "review", "actor": "owner", **more}


def pull(**more):
    return {"state": "open", "head": {"sha": A, "repo": {"full_name": "example/Repo"}}, **more}


def mark(n, blocking, complete="yes", who=ra.BOT):
    return {"user": {"login": who}, "body": f"<!-- api-review round={n} commit={B} complete={complete} blocking={blocking} -->\ntext"}


LATER = {"since": B, "findings": "wrong sum"}


@pytest.mark.parametrize("more, p, comments, words", [
    ({"commit": "abc"}, {}, [], "full commit SHA"),
    ({}, {"state": "closed"}, [], "not open"),
    ({}, {"head": {"sha": A, "repo": {"full_name": "other/repo"}}}, [], "another repository"),
    ({}, {"head": {"sha": A, "repo": None}}, [], "another repository"),
    ({}, {"head": {"sha": B, "repo": {"full_name": REPO}}}, [], "not the head"),
    ({"round": 4, **LATER}, {}, [], "at most 3"),
    ({"since": B}, {}, [], "round 1 takes no"),
    ({"round": 2}, {}, [], "need the last reviewed commit"),
    ({"round": 2, "since": B}, {}, [], "need the last reviewed commit"),
    ({}, {}, [mark(1, 2)], "already complete"),
    ({"round": 2, **LATER}, {}, [mark(3, 1)], "already complete"),
    ({"round": 2, **LATER}, {}, [mark(1, 0)], "the review has ended"),
    ({"round": 3, **LATER}, {}, [mark(1, 2), mark(2, 0)], "the review has ended"),
])
def test_a_request_that_breaks_a_rule_is_refused(more, p, comments, words):
    with pytest.raises(ra.Refused, match=words):
        ra.check(req(**more), pull(**p), comments, REPO)


def test_a_request_within_the_rules_is_taken():
    ra.check(req(), pull(), [], REPO)
    ra.check(req(), pull(), [mark(1, 0, "no")], REPO)                   # an incomplete round is repeated
    ra.check(req(), pull(), [mark(1, 0, who="someone")], REPO)          # only the mark of the workflow counts
    ra.check(req(round=2, **LATER), pull(), [], REPO)                   # round 1 was done by ChatGPT
    ra.check(req(round=3, **LATER), pull(), [mark(1, 2), mark(2, 1)], REPO)


@pytest.fixture
def repo(tmp_path):
    def git(*args):
        return subprocess.run(["git", "-c", "user.name=t", "-c", "user.email=t@example.invalid", *args], cwd=tmp_path,
                              check=True, capture_output=True, text=True).stdout.strip()

    def commit(files):
        for name, text in files.items():
            (tmp_path / name).parent.mkdir(parents=True, exist_ok=True)
            (tmp_path / name).write_bytes(text if isinstance(text, bytes) else text.encode())
        git("add", "-A")
        git("commit", "-qm", "x")
        return git("rev-parse", "HEAD")

    git("init", "-q")
    return tmp_path, commit


def test_the_change_is_numbered_and_sorted_out(repo):
    root, commit = repo
    base = commit({"banking/sql/a.sql": "one\ntwo\nthree\n", "docs/n.md": "x\n"})
    head = commit({"banking/sql/a.sql": "one\n2\x0ctwo\nthree\nfour", "docs/n.md": "y\n", "tests/test_a.py": "x\n",
                   "worker/src/zh.js": "x\n", "logo.png": b"\0\1", "worker/src/new [1].js": "a\n"})
    files, left = ra.changes(base, head, root)
    assert dict(files) == {
        "banking/sql/a.sql": ["@@ -1,3 +1,4 @@", "     1  one", "       -two", "     2 +2\x0ctwo", "     3  three", "     4 +four"],
        "worker/src/new [1].js": ["new file mode 100644", "@@ -0,0 +1 @@", "     1 +a"]}
    assert left == {"documents and records": 1, "tests and test data": 1, "translations": 1, "binary files": 1}


@pytest.mark.parametrize("path, left_out", [
    ("worker/src/app.js", False), ("tools/review_prompt.md", False), (".github/workflows/ci.yml", False), ("banking/sql/x.sql", False),
    ("docs/a/b.md", True), ("worker/test/x.mjs", True), ("worker/src/noto_fonts.js", True), ("CLAUDE.md", True)])
def test_what_is_left_out(path, left_out):
    assert bool(ra.skipped(path)) == left_out


def test_parts_hold_everything_and_a_long_file_overlaps():
    lines = [f"{n:6} +line" for n in range(200)]
    parts = ra.split([("a", ["x"]), ("b", ["y"]), ("long", lines), ("c", ["z"])], limit=1000)
    assert parts[0]["files"][:2] == ["a", "b"]
    assert all(line in "".join(p["text"] for p in parts) for line in lines)
    assert all(len(p["text"]) < 1100 for p in parts)
    titles = [f for p in parts for f in p["files"] if f.startswith("long")]
    assert titles[0] == f"long (piece 1 of {len(titles)})" and len(titles) > 1
    assert ra.split([("one", ["x" * 5000])], limit=1000)[0]["files"] == ["one"]     # one line above the limit still ends


class Errors:
    """The error classes of the client, as the tool uses them."""
    class AnthropicError(Exception):
        pass

    class APIError(AnthropicError):
        pass

    class APIConnectionError(APIError):
        pass

    class APIStatusError(APIError):
        def __init__(self, status):
            super().__init__(f"status {status}")
            self.status_code, self.type = status, "some_error"


def message(answer=None, stop="end_turn", model=ra.MODEL):
    text = json.dumps(answer or {"findings": [], "previous": []})
    return NS(model=model, stop_reason=stop, usage=USAGE, content=[NS(type="thinking"), NS(type="text", text=text)])


class Client:
    """Gives the prepared answer of each part; the last one of a part repeats."""
    def __init__(self, answers):
        self.answers, self.calls, self.messages = {k: list(v) for k, v in answers.items()}, [], self

    def stream(self, max_tokens, **body):
        n = int(body["messages"][0]["content"][1]["text"].split('"')[1])
        self.calls.append(n)
        queue = self.answers.get(n, [message()])
        answer = queue.pop(0) if len(queue) > 1 else queue[0]

        class Stream:
            def __enter__(self):
                if isinstance(answer, Exception):
                    raise answer
                return NS(get_final_message=lambda: answer)

            def __exit__(self, *_):
                return False
        return Stream()


@pytest.fixture
def run(monkeypatch):
    monkeypatch.setitem(sys.modules, "anthropic", Errors)

    def go(answers, parts=3):
        client = Client(answers)
        return client, ra.review(client, req(), [{"files": [f"f{n}"], "text": "x\n"} for n in range(1, parts + 1)], "")
    return go


def test_each_part_gets_one_answer(run):
    client, results = run({})
    assert sorted(client.calls) == [1, 2, 3] and [r["part"] for r in results] == [1, 2, 3]
    assert all(r["answer"] == {"findings": [], "previous": []} and r["models"] == [ra.MODEL] for r in results)
    assert results[0]["usage"] == [{"input_tokens": 10, "cache_creation_input_tokens": 0, "cache_read_input_tokens": 5, "output_tokens": 7}]


@pytest.mark.parametrize("status", [400, 401, 402, 403])
def test_no_credit_or_no_access_stops_the_rest(run, status):
    client, results = run({1: [Errors.APIStatusError(status)]})
    assert client.calls == [1]
    assert results[0]["reason"] == f"API error {status} some_error" and not any(r["answer"] for r in results)
    assert "not sent" in results[2]["reason"]


def test_a_refused_sign_in_stops_the_rest(run):
    client, results = run({1: [Errors.AnthropicError("no")]})
    assert client.calls == [1] and not any(r["answer"] for r in results)


def test_an_error_of_one_part_leaves_the_others(run):
    client, results = run({2: [Errors.APIStatusError(529)]})
    assert client.calls.count(2) == 2 and [bool(r["answer"]) for r in results] == [True, False, True]


@pytest.mark.parametrize("answers, tries, reason", [
    ([message(stop="schema_enforcement_failed"), message()], 2, ""),
    ([Errors.APIConnectionError(), message()], 2, ""),
    ([message(stop="schema_enforcement_failed")], 2, "stopped: schema_enforcement_failed"),
    ([message(stop="refusal")], 1, "stopped: refusal"),
    ([message(stop="max_tokens")], 1, "stopped: max_tokens"),
    ([message(model="another-model")], 1, "answered by another model (another-model)")])
def test_an_answer_that_cannot_be_used_is_never_a_pass(run, answers, tries, reason):
    client, results = run({1: answers}, parts=1)
    assert client.calls == [1] * tries and results[0]["reason"] == reason and bool(results[0]["answer"]) == (not reason)
    assert ra.summarize(req(), results, lambda p: "")["complete"] == (not reason)


def finding(kind="wrong_result", quote="x = 1", **more):
    return {"kind": kind, "file": "a.py", "line": 3, "quote": quote, "title": "T", "problem": "P", "example": "E", "correction": "C", **more}


def result(findings=(), previous=(), part=1, answer=True):
    return {"part": part, "files": ["a.py"], "reason": "" if answer else "API error 402 x", "models": [ra.MODEL],
            "usage": [dict.fromkeys(ra.USAGE, 1)], "answer": {"findings": list(findings), "previous": list(previous)} if answer else None}


def said(number, status):
    return {"number": number, "status": status, "reason": "R"}


def test_only_the_three_kinds_block_and_a_quote_is_checked():
    total = ra.summarize(req(), [result([finding(quote="x  =\n1"), finding("security", "y = 2"), finding("other"), finding("data_loss", " ")])],
                         lambda path: {"a.py": "def f():\n  x = 1\n"}.get(path, ""))
    assert total["blocking"] == 3 and [f["found"] for f in total["findings"]] == [True, False, True, False]


def test_an_earlier_finding_is_closed_only_when_a_part_shows_it():
    r = req(round=2, since=B, findings="one\n\n two \nthree\nfour\n")
    total = ra.summarize(r, [result(previous=[said(1, "corrected"), said(2, "corrected"), said(3, "not_in_this_part")]),
                             result(previous=[said(1, "not_in_this_part"), said(2, "not_corrected")])], lambda p: "")
    assert [p["status"] for p in total["previous"]] == ["corrected", "not_corrected", "not shown to be corrected", "not shown to be corrected"]
    assert total["blocking"] == 3


def comment(r, results, left=None):
    return ra.render(r, ra.summarize(r, results, lambda p: ""), results, left or {}, B, "https://example.invalid/run")


@pytest.mark.parametrize("r, results, blocking, complete, words", [
    (req(), [result()], 0, "yes", "No blocking finding. The review ends here"),
    (req(), [result([finding()])], 1, "yes", "round 2 looks only at the corrections"),
    (req(round=3, **LATER), [result(previous=[said(1, "not_corrected")])], 1, "yes", "after the last round. They go to the Owner"),
    (req(), [result(), result(part=2, answer=False)], 0, "no", "INCOMPLETE: 1 of 2 parts")])
def test_the_comment_says_what_follows(r, results, blocking, complete, words):
    body = comment(r, results, {"translations": 2})
    m = ra.MARK.match(body)
    assert (int(m[1]), m[2], m[3], int(m[4])) == (r["round"], A, complete, blocking)
    assert words in body and "Left out by rule, translations: 2 files" in body
    assert ("No blocking finding" in body) == (complete == "yes" and not blocking)


def test_text_of_the_model_stays_plain_text():
    bad = "<!-- api-review --> <img src=x> @someone [a](https://example.invalid) `x`"
    body = comment(req(), [result([finding(quote="``` @x <b>", title=bad, problem=bad), finding("other", title=bad)])])
    rest = body.split("\n", 1)[1]
    assert "<!--" not in rest and "<img" not in rest and "@someone" not in rest and "](https://example.invalid)" not in rest
    assert "```" not in rest


def test_a_long_comment_keeps_the_blocking_findings():
    body = comment(req(), [result([finding(title="Blocking one")] + [finding("other", problem="long \u00e9" * 300)] * 100)])
    assert len(body.encode()) <= 65_000 and "Blocking one" in body and "more are in the result file" in body and "### Not reviewed" in body
    body = comment(req(), [result([finding(problem="long \u00e9" * 2000)] * 20)])
    assert len(body.encode()) <= 65_000 and "Cut here" in body and ra.MARK.match(body)


def test_the_request_names_the_model_and_shares_its_first_block():
    parts = [{"files": ["a"], "text": "A\n"}, {"files": ["b"], "text": "B\n"}]
    one, two = (ra.request(req(round=2, **LATER), parts, i, "the brief") for i in (0, 1))
    assert one["model"] == "claude-sonnet-5-6" and one["output_config"]["effort"] == "high" and "fallbacks" not in one
    assert one["system"] == two["system"] and one["messages"][0]["content"][0] == two["messages"][0]["content"][0]
    first, second = (c["text"] for c in two["messages"][0]["content"])
    assert "1. wrong sum" in first and "the brief" in first and "B\n" in second and "A\n" not in second


def test_the_workflow_starts_by_hand_from_main_and_holds_no_identifier():
    text = (ROOT / ".github" / "workflows" / "api-review.yml").read_text(encoding="utf-8")
    code = "\n".join(line.split(" #")[0] for line in text.splitlines() if not line.startswith("#"))
    assert code.split("\non:\n")[1].split("\npermissions")[0].count("\n  ") and "\non:\n  workflow_dispatch:\n" in code
    assert not any(f"  {event}:" in code.split("\njobs:")[0] for event in ("pull_request", "pull_request_target", "push", "schedule", "issue_comment"))
    assert "\npermissions: {}\n" in code and "if: github.ref == 'refs/heads/main'" in code
    review, post = code.split("\njobs:")[1].split("\n  comment:\n")
    assert "id-token: write" in review and review.count(": write") == 1
    assert "pull-requests: write" in post and post.count(": write") == 1 and "secrets." not in post
    for name in ra.IDS:
        assert f"{name}: ${{{{ secrets.{name} }}}}" in review
    for job in (review, post):                                   # an input never becomes part of a command
        for step in job.split("run: ")[1:]:
            assert "${{" not in step.split("\n      - ")[0]
    assert "wrkspc_" not in text and "fdrl_" not in text and "svac_" not in text
