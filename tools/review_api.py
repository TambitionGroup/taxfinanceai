#!/usr/bin/env python3
# Copyright 2026 the TaxFinanceAI authors
# SPDX-License-Identifier: Apache-2.0
"""One review round by the Claude API: of a pull request (TFAI-DEC-DEVOPS-008) or of a block (TFAI-DEC-DEVOPS-009).

Runs only inside .github/workflows/api-review.yml, always from main; the inputs of that run come as environment
variables. It reads the reviewed commit with git and never runs any of its code. Steps:

1. Check the request: an open pull request of this repository, its exact head commit, and the limit of rounds.
2. Take the change (round 1: since the target branch; round 2 and 3: since the last reviewed commit), leave out what
   cannot hold a blocking problem (SKIP) and split the rest into parts.
   A block (BLOCK and FILES) is a part of the program under a name of its own. Its first round takes the files named in
   the list file whole, later rounds their change since the last reviewed commit. Nothing that is named is left out.
3. MODE=count: ask the API for the number of input tokens, which costs nothing, and stop.
   MODE=review: one request for each part, then one comment for the pull request.

A part without a usable answer makes the round INCOMPLETE; it never counts as passed. No other model takes over.
"""
import json
import os
import re
import secrets
import subprocess
import sys
import urllib.request
from concurrent.futures import ThreadPoolExecutor
from fnmatch import fnmatch
from pathlib import Path
from threading import Event
from types import SimpleNamespace

ROOT = Path(__file__).resolve().parent.parent
MODEL = "claude-sonnet-5-6"
EFFORT = "high"
ROUNDS = 3                  # of a pull request; a block has no limit
PART_CHARS = 240_000        # about 75,000 tokens: small enough to be read closely
OVERLAP_LINES = 40          # repeated when one file has to be cut
BRIEF_CHARS = 240_000
COMMENT_BYTES = 60_000      # GitHub takes 65,536 characters
COMMENTS = 4                # of one round of a block
WORKERS = 3
BOT = "github-actions[bot]"
SHA = re.compile(r"[0-9a-f]{40}")
NAME = re.compile(r"[a-z0-9][a-z0-9-]{0,40}")
MARK = re.compile(r"<!-- api-review (?:block=(?P<block>[a-z0-9-]+) )?round=(?P<round>\d+) commit=(?P<commit>[0-9a-f]{40}) "
                  r"complete=(?P<complete>yes|no) blocking=(?P<open>\d+) -->")
RANGE = re.compile(r"(.+)#L(\d+)-L(\d+)")
SKIP = {
    "documents and records": ("docs/*", "evidence/*", "governance/*", "Engineering_Knowledge/*", "README*.md",
                              "AGENTS.md", "CLAUDE.md"),
    "tests and test data": ("tests/*", "worker/test/*", "agent/test/*"),
    "translations": ("worker/src/zh.js", "worker/src/zht.js"),
    "generated fonts": ("worker/src/*_fonts.js",),
}
KINDS = {"data_loss": "loss of data", "wrong_result": "wrong amount or result", "security": "security"}
TEXT = {"type": "string"}


def obj(**fields):
    return {"type": "object", "properties": fields, "required": list(fields), "additionalProperties": False}


def schema(kinds, **more):
    return obj(
        findings={"type": "array", "items": obj(
            kind={"type": "string", "enum": kinds}, file=TEXT, line={"type": "integer"}, quote=TEXT,
            title=TEXT, problem=TEXT, example=TEXT, correction=TEXT)},
        previous={"type": "array", "items": obj(
            number={"type": "integer"}, status={"type": "string", "enum": ["corrected", "not_corrected", "not_in_this_part"]},
            reason=TEXT)}, **more)


# What differs between the two kinds of review. ``open``: the kinds of a finding that need a correction.
CHANGE = SimpleNamespace(prompt="review_prompt.md", effort=EFFORT, max_tokens=100_000, open=KINDS,
                         schema=schema([*KINDS, "other"]))
BLOCK = SimpleNamespace(prompt="review_prompt_block.md", effort="xhigh", max_tokens=128_000,
                        open={"BLOCKING": "blocking", "NORMAL": "normal"},
                        schema=schema(["BLOCKING", "NORMAL", "SMALL"], files_read={"type": "array", "items": TEXT}))


def kind_of(req):
    return BLOCK if req["block"] else CHANGE


class Refused(Exception):
    """The request does not meet the rules; nothing was sent to the API."""


def git(*args, root=ROOT):
    return subprocess.run(["git", "-c", "core.quotePath=false", *args], cwd=root, capture_output=True, check=True
                          ).stdout.decode("utf-8", "replace")


def gh(path):
    pages = subprocess.run(["gh", "api", "--paginate", "--slurp", path], capture_output=True, check=True).stdout
    return json.loads(pages)


# 1. The request

def check(req, pull, comments, repo):
    """Refuse a request that breaks a rule of the review."""
    for name in ("commit", "since"):
        if req[name] and not SHA.fullmatch(req[name]):
            raise Refused(f"{name} is not a full commit SHA")
    if pull["state"] != "open":
        raise Refused("the pull request is not open")
    if (pull["head"]["repo"] or {}).get("full_name", "").lower() != repo.lower():
        raise Refused("the pull request comes from another repository")
    if bool(req["block"]) != bool(req["files"]):
        raise Refused("a block needs its name and its list of files")
    if req["block"]:
        if not NAME.fullmatch(req["block"]):
            raise Refused("the name of a block has small letters, digits and hyphens only")
        if not req["brief"]:
            raise Refused("a block needs a brief with the standard of its review")
    elif pull["head"]["sha"] != req["commit"]:
        raise Refused("the commit is not the head of the pull request")
    if req["round"] < 1:
        raise Refused("rounds are counted from 1")
    if req["round"] > ROUNDS and not req["block"]:
        raise Refused(f"there are at most {ROUNDS} rounds")
    if req["round"] == 1 and (req["since"] or req["findings"]):
        raise Refused("round 1 takes no earlier commit and no findings")
    if req["round"] > 1 and not (req["since"] and req["findings"]):
        raise Refused("a later round needs the last reviewed commit and the findings that were corrected")
    done = [m for c in comments if c["user"]["login"] == BOT and (m := MARK.match(c["body"]))
            and m["complete"] == "yes" and (m["block"] or "") == req["block"]]
    if any(int(m["round"]) >= req["round"] for m in done):
        raise Refused(f"round {req['round']} or a later one is already complete")
    if done and max(done, key=lambda m: int(m["round"]))["open"] == "0":
        raise Refused("the last round found nothing that needs a correction: the review has ended")


# 2. The change

def skipped(path):
    return next((reason for reason, globs in SKIP.items() if any(fnmatch(path, g) for g in globs)), None)


def numbered(patch):
    """The patch of one file with the line numbers of the new version."""
    out, n = [], None
    for line in patch.split("\n")[:-1]:
        if m := re.match(r"@@ -\S+ \+(\d+)", line):
            n = int(m[1])
            out.append(line)
        elif n is None:
            if line.startswith(("new file", "deleted file", "Binary files")):
                out.append(line)
        elif line.startswith("-"):
            out.append(f"{'':6} {line}")
        elif not line.startswith("\\"):
            out.append(f"{n:6} {line}")
            n += 1
    return out


def changes(base, head, root=ROOT, wanted=None):
    """[(path, numbered lines)] of the files to review, and {reason: number of files} of the others. With ``wanted``
    only the files it takes, and no rule leaves one of them out."""
    files, left = [], {}
    for path in git("diff", "--name-only", "--no-renames", "-z", base, head, root=root).split("\0")[:-1]:
        if wanted and not wanted(path):
            continue
        reason = None if wanted else skipped(path)
        if not reason:
            lines = numbered(git("diff", "--no-renames", "--no-ext-diff", "--no-textconv", "--no-color", "--unified=25",
                                 base, head, "--", f":(literal){path}", root=root))
            if not any(line.startswith("Binary files") for line in lines):
                files.append((path, lines))
                continue
            reason = "binary files"
        left[reason] = left.get(reason, 0) + 1
    return files, left


def entries(text):
    """The entries of a list file: one on each line; an empty line and one that starts with # do not count."""
    return [line.strip() for line in text.splitlines() if line.strip() and not line.lstrip().startswith("#")]


def takes(entry, path):
    """An entry is a path, a pattern or path#L10-L200; brackets in a real path are no pattern."""
    m = RANGE.fullmatch(entry)
    return path == (m[1] if m else entry) or (not m and fnmatch(path, entry))


def whole(listed, commit, root=ROOT):
    """(files, left out) like ``changes``, with the named files of the commit as they are. An entry without a file is
    refused, so that a wrong name never looks like a reviewed file."""
    paths = [row.split("\t", 1)[1] for row in git("ls-tree", "-r", "-z", commit, root=root).split("\0")[:-1]
             if row.startswith("100")]
    picked = {}
    for entry in listed:
        hits = [p for p in paths if takes(entry, p)]
        if not hits:
            raise Refused(f"no file for the entry {entry}")
        m = RANGE.fullmatch(entry)
        for path in hits:
            picked.setdefault(path, []).append((int(m[2]), int(m[3])) if m else (1, sys.maxsize))
    files, left = [], {}
    for path, ranges in sorted(picked.items()):
        text = git("show", f"{commit}:{path}", root=root)
        if "\0" in text:
            left["binary files"] = left.get("binary files", 0) + 1
            continue
        rows, out, last = text.removesuffix("\n").split("\n"), [], 0
        for n, row in enumerate(rows, 1):
            if any(a <= n <= b for a, b in ranges):
                if n != last + 1:
                    out.append(f"... lines {last + 1} to {n - 1} are not shown")
                out.append(f"{n:6}  {row}")
                last = n
        if not last:
            raise Refused(f"no line of {path} is in the named range")
        if last < len(rows):
            out.append(f"... lines {last + 1} to {len(rows)} are not shown")
        files.append((path, out))
    return files, left


def block_files(req, root=ROOT):
    """The material of a block: whole files in round 1, later the change since the last reviewed commit, and whole what
    the list names now and did not name then."""
    def listed(commit):
        try:
            return entries(git("show", f"{commit}:{req['files']}", root=root))
        except subprocess.CalledProcessError:
            return None

    now = listed(req["commit"])
    if not now:
        raise Refused("the list of files is not in the reviewed commit, or it is empty")
    if req["round"] == 1:
        return whole(now, req["commit"], root)
    before = listed(req["since"])
    new = [e for e in now if before is not None and e not in before]
    files, left = whole(new, req["commit"], root) if new else ([], {})
    sent = {path for path, _ in files}
    more, binary = changes(req["since"], req["commit"], root,
                           lambda path: path not in sent and any(takes(e, path) for e in now))
    return files + more, {k: left.get(k, 0) + binary.get(k, 0) for k in {**left, **binary}}


def split(files, limit=PART_CHARS):
    """Parts of whole files in the order of their paths; only a file above the limit is cut, with an overlap."""
    pieces = []
    for path, lines in files:
        start, count = 0, len(pieces)
        while True:
            end, size = start, 0
            while end < len(lines) and (size + len(lines[end]) < limit or end == start):
                size += len(lines[end]) + 1
                end += 1
            pieces.append([path, lines[start:end], size])
            if end >= len(lines):
                break
            start = max(end - OVERLAP_LINES, start + 1)
        if len(pieces) - count > 1:
            for i, piece in enumerate(pieces[count:], 1):
                piece[0] = f"{path} (piece {i} of {len(pieces) - count})"
    parts, size = [], limit
    for title, lines, length in pieces:
        if size + length > limit:
            parts.append({"files": [], "text": ""})
            size = 0
        parts[-1]["files"].append(title)
        parts[-1]["text"] += f"=== {title}\n" + "\n".join(lines) + "\n\n"
        size += length
    return parts


# 3. The API

IDS = ("ANTHROPIC_FEDERATION_RULE_ID", "ANTHROPIC_ORGANIZATION_ID", "ANTHROPIC_SERVICE_ACCOUNT_ID",
       "ANTHROPIC_WORKSPACE_ID")
USAGE = ("input_tokens", "cache_creation_input_tokens", "cache_read_input_tokens", "output_tokens")


def github_identity():
    """A fresh identity token of this run; the API takes each one only once."""
    url = os.environ["ACTIONS_ID_TOKEN_REQUEST_URL"] + "&audience=https://api.anthropic.com"
    ask = urllib.request.Request(url, headers={"Authorization": "Bearer " + os.environ["ACTIONS_ID_TOKEN_REQUEST_TOKEN"]})
    with urllib.request.urlopen(ask, timeout=30) as answer:
        return json.load(answer)["value"]


def api_client():
    import anthropic
    from anthropic.lib.credentials import WorkloadIdentityCredentials
    return anthropic.Anthropic(max_retries=5, credentials=WorkloadIdentityCredentials(
        identity_token_provider=github_identity,
        **{name.removeprefix("ANTHROPIC_").lower(): os.environ[name] for name in IDS}))


def earlier(findings):
    """The findings to check again, one for each line that is not empty."""
    return [line.strip() for line in findings.splitlines() if line.strip()]


def request(req, parts, i, brief):
    names = "\n".join(f"part {n}: {', '.join(p['files'])}" for n, p in enumerate(parts, 1))
    kind, tag = kind_of(req), "files_of_the_block" if req["block"] else "changed_files"
    shared = f"Round {req['round']}{'' if req['block'] else f' of at most {ROUNDS}'}.\n\n<{tag}>\n{names}\n</{tag}>\n"
    if brief:
        shared += f"\n<brief>\n{brief}\n</brief>\n"
    if req["findings"]:
        rows = "\n".join(f"{n}. {text}" for n, text in enumerate(earlier(req["findings"]), 1))
        shared += f"\n<earlier_findings>\n{rows}\n</earlier_findings>\n"
    return {
        "model": MODEL,
        "system": (ROOT / "tools" / kind.prompt).read_text(encoding="utf-8"),
        "thinking": {"type": "adaptive"},
        "output_config": {"effort": kind.effort, "format": {"type": "json_schema", "schema": kind.schema}},
        "messages": [{"role": "user", "content": [
            {"type": "text", "text": shared, "cache_control": {"type": "ephemeral"}},
            {"type": "text", "text": f"<part number=\"{i + 1}\" of=\"{len(parts)}\">\n{parts[i]['text']}</part>\n\n"
                                     "Review this part."}]}],
    }


def for_all(error):
    """An error that every further request would meet as well: no credit, no access, a request the API rejects."""
    return getattr(error, "status_code", None) in (400, 401, 402, 403, 404)


def ask(client, body, max_tokens):
    """(answer or None, reason, messages). One more try when the answer did not meet the schema or broke off; the SDK
    itself repeats only requests that failed before their first byte."""
    import anthropic
    messages = []
    for last in (False, True):
        try:
            with client.messages.stream(max_tokens=max_tokens, **body) as stream:
                message = stream.get_final_message()
        except anthropic.APIError as e:
            if last or for_all(e):
                raise
            continue
        messages.append(message)
        if message.stop_reason != "schema_enforcement_failed":
            break
    if not message.model.startswith(MODEL):
        return None, f"answered by another model ({message.model})", messages
    if message.stop_reason != "end_turn":
        return None, f"stopped: {message.stop_reason}", messages
    return json.loads(next(b.text for b in reversed(message.content) if b.type == "text")), "", messages


def bare(title):
    """The path in the title of a file or of a piece of it."""
    return re.sub(r" \(piece \d+ of \d+\)$", "", title.strip().removeprefix("=== "))


def unread(part, answer):
    """The files of a part of a block that the answer does not name as read."""
    said = {bare(name) for name in answer["files_read"]}
    return sorted({bare(name) for name in part["files"]} - said)


def review(client, req, parts, brief):
    """One result for each part. An error that concerns all parts stops those that have not begun."""
    import anthropic
    stop = Event()

    def one(i):
        result = {"part": i + 1, "files": parts[i]["files"], "answer": None, "reason": "", "usage": [], "models": [],
                  "unread": []}
        if stop.is_set():
            return {**result, "reason": "not sent after the error of another part"}
        try:
            for _ in range(2 if req["block"] else 1):       # once more when files of the part are not named as read
                result["answer"], result["reason"], messages = ask(client, request(req, parts, i, brief),
                                                                   kind_of(req).max_tokens)
                result["usage"] += [{k: getattr(m.usage, k) or 0 for k in USAGE} for m in messages]
                result["models"] = sorted({*result["models"], *(m.model for m in messages)})
                result["unread"] = unread(parts[i], result["answer"]) if req["block"] and result["answer"] else []
                if not result["unread"]:
                    break
        except anthropic.APIStatusError as e:
            result["reason"] = f"API error {e.status_code} {e.type}"
            if for_all(e):
                stop.set()
            print(f"part {i + 1}: {e}", file=sys.stderr)
        except Exception as e:                      # one part never takes the answers of the others with it
            result["reason"] = type(e).__name__
            if isinstance(e, anthropic.AnthropicError) and not isinstance(e, anthropic.APIError):
                stop.set()                          # such as a refused sign-in
            print(f"part {i + 1}: {e!r}", file=sys.stderr)
        print(f"part {i + 1} of {len(parts)}: {result['reason'] or 'reviewed'}", flush=True)
        return result

    first = one(0)                                  # alone, so that the others read the shared text from the cache
    with ThreadPoolExecutor(WORKERS) as pool:
        return [first, *pool.map(one, range(1, len(parts)))]


# 4. The result

def squeeze(text):
    return re.sub(r"\s+", " ", text).strip()


def summarize(req, results, text_of):
    """Count what is open. ``text_of(path)`` gives a reviewed file with its removed lines, to find the quotes in."""
    findings = [f for r in results if r["answer"] for f in r["answer"]["findings"]]
    for f in findings:
        f["found"] = bool(squeeze(f["quote"])) and squeeze(f["quote"]) in squeeze(text_of(bare(f["file"])))
    previous = []
    for n, text in enumerate(earlier(req["findings"]), 1):
        said = [p for r in results if r["answer"] for p in r["answer"]["previous"] if p["number"] == n]
        hit = next((p for s in ("not_corrected", "corrected") for p in said if p["status"] == s), None)
        previous.append({"number": n, "text": text, "status": hit["status"] if hit else "not shown to be corrected",
                         "reason": hit["reason"] if hit else ""})
    blocking = [f for f in findings if f["kind"] in kind_of(req).open]
    still = [p for p in previous if p["status"] != "corrected" and not (req["block"] and p["text"].startswith("SMALL"))]
    return {"complete": all(r["answer"] and not r.get("unread") for r in results), "findings": findings,
            "previous": previous, "blocking": len(blocking) + len(still)}


def plain(text):
    """Text of the model as plain text in a comment: no markup, no mention of a person, no link."""
    text = re.sub(r"([\\`*_\[\]#|~])", r"\\\1", squeeze(text)).replace("&", "&amp;").replace("<", "&lt;")
    return text.replace("@", "@\u200b").replace("://", ":\u200b//")


def code(text):
    return "`` " + squeeze(text)[:300].replace("`", "'") + " ``"


def verdict(req, total, results):
    if not total["complete"]:
        missing = sum(not r["answer"] or bool(r.get("unread")) for r in results)
        return (f"INCOMPLETE: {missing} of {len(results)} parts have no {'full ' if req['block'] else ''}answer. "
                "This round does not count as passed. Repeat it"
                + ("." if req["block"] else ", or use a Claude session when the credit of the API is used up."))
    if req["block"]:
        if total["blocking"]:
            return f"{total['blocking']} to correct. Round {req['round'] + 1} looks at the corrections."
        return "Nothing is left but wording or look. The review of this block ends here."
    if not total["blocking"]:
        return "No blocking finding. The review ends here; there is no further round."
    if req["round"] < ROUNDS:
        return f"{total['blocking']} blocking. Correct only these; round {req['round'] + 1} looks only at the corrections."
    return f"{total['blocking']} blocking after the last round. They go to the Owner for a decision; there is no further round."


def facts(req, results, base, run_url):
    """Commit, model, tokens and run of a round, as a list."""
    used = {k: sum(u[k] for r in results for u in r["usage"]) for k in USAGE}
    models = ", ".join(sorted({m for r in results for m in r["models"]})) or "none"
    return [f"- Commit {req['commit']}, " + (f"compared with {base}" if base else "named files whole"),
            f"- Model reported by the API: {models}, effort {kind_of(req).effort}; {len(results)} parts",
            f"- Tokens: {used['input_tokens'] + used['cache_creation_input_tokens'] + used['cache_read_input_tokens']:,} in "
            f"({used['cache_read_input_tokens']:,} from the cache), {used['output_tokens']:,} out",
            f"- [Run on GitHub]({run_url}), started by {plain(req['actor'])}. No test was run by this review.", ""]


def mark(req, total):
    return (f"<!-- api-review {'block=' + req['block'] + ' ' if req['block'] else ''}round={req['round']} "
            f"commit={req['commit']} complete={'yes' if total['complete'] else 'no'} blocking={total['blocking']} -->")


CLOSING = "This is a review by an AI, not a test and not an acceptance. The Owner approves every step and every merge."


def render_block(req, total, results, left, base, run_url):
    """The comments of one round of a block: every finding whole, over several comments when one is too short."""
    top = [mark(req, total) + f"\n## Review of the block {req['block']} by the Claude API, round {req['round']}\n\n"
           f"**{verdict(req, total, results)}**\n", "\n".join(facts(req, results, base, run_url))]
    if total["previous"]:
        top.append("### Earlier findings\n")
        top += [f"{p['number']}. {p['status'].replace('_', ' ')}: {plain(p['text'])[:400]}"
                + (f" ({plain(p['reason'])})" if p["reason"] else "") for p in total["previous"]]
    rows = []
    for name in ("BLOCKING", "NORMAL", "SMALL"):
        of_kind = [f for f in total["findings"] if f["kind"] == name]
        rows += [f"\n### {name}: {len(of_kind)}\n"]
        rows += [f"**{name} {n}. {plain(f['title'])}**\n\n{code(f['file'])} line {f['line']}: {code(f['quote'])}"
                 + ("" if f["found"] else " (this quote is not in the reviewed text: check it first)")
                 + f"\n\n{plain(f['problem'])}\n\nExample: {plain(f['example'])}\n\nCorrection: {plain(f['correction'])}\n"
                 for n, f in enumerate(of_kind, 1)]
    read = ["\n### Files, as the reviewer reports them for each part\n"]
    for r in results:
        names = sorted({bare(f) for f in r["files"]} - set(r.get("unread", [])))
        read.append(f"- Part {r['part']}, " + (f"no answer, {r['reason']}: {', '.join(code(f) for f in r['files'])}" if not r["answer"]
                    else "read: " + (", ".join(map(code, names)) or "none")
                    + (f". NOT named as read: {', '.join(map(code, r['unread']))}" if r.get("unread") else "")))
    read += [f"- Left out, {reason}: {n} files" for reason, n in sorted(left.items())] + ["\n" + CLOSING]
    bodies, room = [""], COMMENT_BYTES - 200
    for piece in top + read[:-1] + rows + read[-1:]:            # the files before the findings, so that no cut hides them
        piece = piece.encode()[:room - 200].decode("utf-8", "ignore")
        if len((bodies[-1] + piece).encode()) > room:
            bodies.append(f"Review of the block {req['block']}, round {req['round']}, continued\n\n")
        bodies[-1] += piece + "\n"
    if len(bodies) > COMMENTS:
        bodies = bodies[:COMMENTS]
        bodies[-1] += "\nCut here; the whole result is in the result file of the run."
    return bodies


def render(req, total, results, left, base, run_url):
    """The comment: the mark that later rounds read comes first."""
    head = [mark(req, total), f"## Independent review by the Claude API, round {req['round']} of at most {ROUNDS}", "",
            f"**{verdict(req, total, results)}**", "", *facts(req, results, base, run_url)]
    if total["previous"]:
        head += ["### Earlier findings", ""]
        head += [f"{p['number']}. {p['status'].replace('_', ' ')}: {plain(p['text'])[:400]}"
                 + (f" ({plain(p['reason'])})" if p["reason"] else "") for p in total["previous"]] + [""]
    blocking = [f for f in total["findings"] if f["kind"] in KINDS]
    other = [f for f in total["findings"] if f["kind"] not in KINDS]
    if blocking:
        head += ["### New blocking findings" if total["previous"] else "### Blocking findings", ""]
    for n, f in enumerate(blocking, 1):
        head += [f"**{n}. {plain(f['title'])}** ({KINDS[f['kind']]})", "", f"{code(f['file'])} line {f['line']}: {code(f['quote'])}"
                 + ("" if f["found"] else " (this quote is not in the reviewed file: check it first)"), "",
                 f"{plain(f['problem'])}", "", f"Example: {plain(f['example'])}", "", f"Correction: {plain(f['correction'])}", ""]
    tail = ["### Not reviewed", ""]
    tail += [f"- Part {r['part']}, {r['reason']}: {', '.join(code(f) for f in r['files'])}" for r in results if not r["answer"]]
    tail += [f"- Left out by rule, {reason}: {n} files" for reason, n in sorted(left.items())]
    if len(tail) == 2:
        tail.append("- Nothing")
    tail += ["", CLOSING]
    for shown in (len(other), 40, 20, 10, 0):
        rows = [f"- {plain(f['title'])}. {code(f['file'])} line {f['line']}. {plain(f['problem'])}" for f in other[:shown]]
        if shown < len(other):
            rows.append(f"- {len(other) - shown} more are in the result file of the run.")
        body = "\n".join(head + (["### Other findings, recorded and not corrected", "", *rows, ""] if other else []) + tail)
        if len(body.encode()) <= COMMENT_BYTES:
            return body
    return body.encode()[:COMMENT_BYTES].decode("utf-8", "ignore") + "\n\nCut here; the whole result is in the result file of the run."


def part_of(old, new, root=ROOT):
    return not subprocess.run(["git", "merge-base", "--is-ancestor", old, new], cwd=root, capture_output=True).returncode


def write_output(name, value):
    end = secrets.token_hex(16)
    with open(os.environ["GITHUB_OUTPUT"], "a", encoding="utf-8") as out:
        out.write(f"{name}<<{end}\n{value}\n{end}\n")


def main():
    env, repo = os.environ, os.environ["GITHUB_REPOSITORY"]
    req = {"pr": int(env["PR"]), "round": int(env["ROUND"]), "actor": env["GITHUB_ACTOR"],
           **{k: env[k.upper()].strip() for k in ("commit", "since", "findings", "brief", "mode", "block", "files")}}
    pull = gh(f"repos/{repo}/pulls/{req['pr']}")[0]
    comments = [c for page in gh(f"repos/{repo}/issues/{req['pr']}/comments?per_page=100") for c in page]
    check(req, pull, comments, repo)
    if empty := [name for name in IDS if not env.get(name)]:
        raise Refused("repository secrets not set: " + ", ".join(empty))
    git("fetch", "--quiet", "origin", req["commit"], pull["base"]["sha"])
    base = req["since"] or ("" if req["block"] else git("merge-base", pull["base"]["sha"], req["commit"]).strip())
    if base and not part_of(base, req["commit"]):
        raise Refused("the earlier commit is not part of the reviewed commit")
    if req["block"]:
        git("fetch", "--quiet", "origin", pull["head"]["sha"])
        if not part_of(req["commit"], pull["head"]["sha"]):
            raise Refused("the commit is not part of the pull request")
    files, left = block_files(req) if req["block"] else changes(base, req["commit"])
    if not files:
        raise Refused("nothing to review: no named file has changed" if req["block"] else
                      "nothing to review: every changed file is left out by rule")
    parts = split(files)
    brief = git("show", f"{req['commit']}:{req['brief']}") if req["brief"] else ""
    if len(brief) > BRIEF_CHARS:
        raise Refused("the brief is too long")
    print(f"{len(files)} files in {len(parts)} parts; left out: {left}", flush=True)
    client = api_client()
    if req["mode"] != "review":
        tokens = [client.messages.count_tokens(**request(req, parts, i, brief)).input_tokens for i in range(len(parts))]
        line = f"{len(files)} files, {len(parts)} parts, {sum(tokens):,} input tokens (largest part {max(tokens):,}). Nothing was reviewed."
        print(line)
        with open(env["GITHUB_STEP_SUMMARY"], "a", encoding="utf-8") as out:
            out.write(line + "\n")
        return
    results = review(client, req, parts, brief)
    texts = dict(files)
    total = summarize(req, results, lambda path: "\n".join(line[8:] for line in texts.get(path, [])))
    run_url = f"{env['GITHUB_SERVER_URL']}/{repo}/actions/runs/{env['GITHUB_RUN_ID']}"
    Path("review-result.json").write_text(json.dumps({"request": req, "base": base, "left_out": left, "total": total,
                                                      "parts": results}, indent=1), encoding="utf-8")
    bodies = (render_block(req, total, results, left, base, run_url) if req["block"] else
              [render(req, total, results, left, base, run_url)])
    for n, body in enumerate(bodies, 1):
        write_output("comment" if n == 1 else f"comment{n}", body)
    write_output("complete", "yes" if total["complete"] else "no")


if __name__ == "__main__":
    try:
        main()
    except Refused as e:
        sys.exit(f"::error::{e}")
