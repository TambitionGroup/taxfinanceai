"""H-2 §11.3 real-data admission (Operator, run by the Owner). The command fetches every piece of evidence itself;
nothing is accepted as a typed claim. The independent-closure check reads the Owner-approved required-review list
(``governance/admission/REQUIRED_REVIEWS.json``, approved by its SHA-256 at admission), fetches each record (a
pre-D-16 record from its pinned commit in this repository; a D-16 record and its request from the pull request's
comments on GitHub), and reconciles the required findings against the records' latest dispositions. The database
re-checks every version the evidence bundle names in the admission transaction (``tfai_op_admit``)."""
import hashlib
import json
import re
import subprocess
import urllib.error
import urllib.request
from pathlib import Path

PROCEDURE_VERSION = "H2-DRILL-1"  # §11.1 drill procedure (runbook §8.3)
PHASE1_DECISION = "TFAI-DEC-MVP-DEV-06H"  # phase-1 admission without drill and attestation (H-03)
EXEMPT_FINDINGS = {"H2-B06": "D-12 Owner risk acceptance (conversation approval)"}  # fixed by Owner decision, not config
SUCCESSOR_PATHS = ("evidence/", "release/", "docs/reviews/")
# The Owner's required-review list: configuration approved by its SHA-256 typed at admission (--approve-review-list),
# not code. It names the final implementation review, so it can only be completed after that review; saving it after
# the reviewed commit is not an unreviewed change. Exactly this file, no other path under governance/.
OWNER_CONFIG_FILES = ("governance/admission/REQUIRED_REVIEWS.json",)
# REV-022 H2I-B04: D-15 (Owner decision) requires the blocking findings of these records closed; the list may add
# records, never drop these
MANDATORY_RECORDS = ("TFAI-MVP-REV-CHATGPT-014", "TFAI-MVP-REV-CHATGPT-015", "TFAI-MVP-REV-CHATGPT-016",
                     "TFAI-MVP-REV-CHATGPT-017")
BLOCKER_RE = re.compile(r"^[A-Z0-9][A-Z0-9-]*-B[0-9]+$")
REQUEST_COMMIT_RE = re.compile(r"commit to review\W*([0-9a-f]{7,40})(?![0-9a-f])", re.I)
# REV-023 H2I-B04: the designation is one labelled line ("Commit to review:"), not any mention of the phrase
DESIGNATION_LINE_RE = re.compile(r"^[\s*_>|-]*commit to review[\s*_]*:", re.I)
VERDICT_LINE_RE = re.compile(r"^\|?\s*Verdict\s*(?:\||\t)", re.M)
COMMIT_LINE_RE = re.compile(r"^\|?\s*Commit reviewed\s*(?:\||\t)", re.M)
SEQUENCE_RE = re.compile(r"-([0-9]+)$")
RECORD_ID_RE = re.compile(r"^TFAI-[A-Z0-9-]+$")
FINDING_RE = re.compile(r"^[A-Z0-9][A-Z0-9-]*-[BN][0-9]+$")
DISPOSITIONS = ("PARTIALLY_CLOSED", "NOT REOPENED", "REOPENED", "CLOSED", "OPEN")
COMMIT_ROW_RE = re.compile(r"^\|?\s*Commit reviewed\s*(?:\||\t)\s*`?([0-9a-f]{7,40})", re.M)
# REV-024 H2I-B04: a state cell is exactly one known disposition, optionally followed by a reason after a separator
STATE_RE = re.compile(r"^(PARTIALLY_CLOSED|NOT REOPENED|REOPENED|CLOSED|OPEN)(?:\s+[—–:(-].*|\s*[—–:].*)?$")
HEX_RE = re.compile(r"(?<![0-9A-Za-z])[0-9a-f]{7,40}(?![0-9A-Za-z])")


class AdmissionRefused(Exception):
    pass


def sha256(data):
    return hashlib.sha256(data if isinstance(data, bytes) else data.encode("utf-8")).hexdigest()


def canonical(obj):
    return json.dumps(obj, sort_keys=True, separators=(",", ":"), default=str)


class GitHub:
    """Reads one issue or PR comment through the GitHub REST API (no write; an optional token from the
    environment, never stored)."""

    def __init__(self, token=None):
        self.token = token

    def comment(self, repository, comment_id):
        req = urllib.request.Request(f"https://api.github.com/repos/{repository}/issues/comments/{int(comment_id)}",
                                     headers={"accept": "application/vnd.github+json", "user-agent": "tfai-admission",
                                              **({"authorization": f"Bearer {self.token}"} if self.token else {})})
        try:
            with urllib.request.urlopen(req, timeout=30) as res:  # noqa: S310 (fixed https host)
                doc = json.loads(res.read())
        except urllib.error.HTTPError as e:
            raise AdmissionRefused(f"comment {comment_id} not readable (HTTP {e.code})") from None
        except (urllib.error.URLError, ValueError):
            raise AdmissionRefused(f"comment {comment_id} not readable") from None
        return {"id": doc.get("id"), "body": doc.get("body") or "", "html_url": doc.get("html_url") or "",
                "author": (doc.get("user") or {}).get("login", "")}


def git(root, *args):
    return subprocess.run(["git", "-C", str(root), *args], check=True, capture_output=True).stdout


def reviewed_commit(text):
    m = COMMIT_ROW_RE.search(text)
    return m.group(1) if m else None


def resolve_commit(root, ref):
    """The full commit a (possibly abbreviated) id names in this repository; refused when unknown or ambiguous."""
    try:
        found = [c for c in git(root, "rev-parse", f"--disambiguate={ref}").decode().split()
                 if git(root, "cat-file", "-t", c).decode().strip() == "commit"]
    except subprocess.CalledProcessError:
        found = []
    if len(found) != 1:
        raise AdmissionRefused(f"commit {ref} is {'ambiguous' if found else 'unknown'} in this repository")
    return found[0]


class Ambiguous(Exception):
    """A record or request names something more than once (REV-023 H2I-B04): never resolved by taking the first."""


def designated_commit(request_text):
    """REV-022/023/024 H2I-B04: the commit the request designates on its one 'Commit to review:' line. None when there
    is no such line or it names no commit; Ambiguous when there is more than one designation line, or the line names
    commits that are not one and the same (a full id and its own abbreviation are the same commit) in its sentence."""
    lines = [ln for ln in request_text.splitlines() if DESIGNATION_LINE_RE.match(ln)]
    if len(lines) > 1:
        raise Ambiguous("conflicting or repeated commit designation")
    if not lines:
        return None
    # the designation is the sentence after the label (to the first ". " or the end of the line): every commit id in
    # it must be the same commit; what follows (a corrections range, for example) is not part of it
    value = re.split(r"\.\s", lines[0].split(":", 1)[1], maxsplit=1)[0]
    ids = sorted(set(HEX_RE.findall(value)), key=len)
    if not ids:
        return None
    if any(not ids[-1].startswith(i) for i in ids):
        raise Ambiguous("conflicting or repeated commit designation")
    return ids[-1]


VERDICTS = ("APPROVE", "APPROVE_WITH_CONDITIONS", "REQUEST_CHANGES")


def _row_cells(line):
    """The cells of one pipe- or tab-separated table row, emphasis and code marks removed. REV-026 H2I-B04: only one
    optional framing pipe is removed at each end of a pipe row, and tabs are never stripped, so an empty cell (inside
    the row or at its boundary, a trailing tab included) stays a cell and counts."""
    row = line.rstrip("\r\n").strip(" ")
    if row.startswith("|"):
        row = row[1:]
    if row.endswith("|"):
        row = row[:-1]
    return [c.strip().strip("*`").strip() for c in re.split(r"\||\t", row)]


def _is_table_row(line):
    """REV-028 H2I-B04: the same row recognition as ``_row_cells`` and the label patterns, which accept pipe rows with
    or without framing pipes: any line with a pipe or a tab is a table row."""
    return "|" in line or "\t" in line


def _header_value(text, line_re, name):
    """REV-025 H2I-B04: the value of the one header row ``name``. The row is exactly two cells (label and value) in
    both supported formats (D-16 pipe rows and the legacy tab rows of REV-018), the value non-empty. A repeated row,
    an extra cell or an empty value is Ambiguous, never resolved by taking a part of the row."""
    # REV-027 H2I-B04: a header row is any table row (pipe or tab separated) with a cell that is exactly the label,
    # wherever the cell is: a row with an extra leading cell is still that header and is refused below, never
    # skipped. Prose that only mentions the label is not a table row and is not a header.
    rows = [ln for ln in text.splitlines()
            if line_re.match(ln) or (_is_table_row(ln) and any(c.lower() == name.lower() for c in _row_cells(ln)))]
    if len(rows) > 1:
        raise Ambiguous(f"more than one '{name}' row")
    if not rows:
        return None
    cells = _row_cells(rows[0])
    if len(cells) != 2 or cells[0].lower() != name.lower() or not cells[1]:
        raise Ambiguous(f"malformed '{name}' row")
    return cells[1]


def verdict(text):
    """REV-025 H2I-B04: the one Verdict row; its value is exactly one known verdict (no prefix match)."""
    value = _header_value(text, VERDICT_LINE_RE, "Verdict")
    if value is not None and value not in VERDICTS:
        raise Ambiguous("malformed 'Verdict' value")
    return value


def single_reviewed_commit(text):
    """REV-023/024/025 H2I-B04: the one 'Commit reviewed' row; its value is exactly one commit id, alone in the row."""
    value = _header_value(text, COMMIT_LINE_RE, "Commit reviewed")
    if value is not None and not re.fullmatch(r"[0-9a-f]{7,40}", value):
        raise Ambiguous("malformed 'Commit reviewed' value")
    return value


def dispositions(text):
    """({finding: disposition}, conflicts, malformed, duplicates) from the finding tables of one record. REV-024
    H2I-B04: a state cell must be exactly a known disposition (a reason may follow after a separator); a blocking
    finding's row with any other state, an empty one included, is malformed; a finding listed twice in one table is a
    duplicate; a finding with two different dispositions in one record is a conflict. None is skipped."""
    out, conflicts, malformed, duplicates = {}, set(), set(), set()
    table = set()
    for line in text.splitlines():
        if not (line.lstrip().startswith("|") or "\t" in line):
            table = set()  # a table (pipe or tab separated) ends at the first line that is not a table row
            continue
        cells = _row_cells(line)
        if not FINDING_RE.match(cells[0]):
            continue
        f = cells[0]
        if len(cells) < 2:  # REV-025 H2I-B04: the finding ID is examined first; a row without a state cell is malformed
            if f in table:
                duplicates.add(f)
            table.add(f)
            if BLOCKER_RE.match(f):
                malformed.add(f)
            continue
        if f in table:
            duplicates.add(f)
        table.add(f)
        m = STATE_RE.match(cells[1])
        if m is None:
            if BLOCKER_RE.match(f):
                malformed.add(f)
            continue
        disp = m.group(1)
        if f in out and out[f] != disp:
            conflicts.add(f)
        out[f] = disp
    return out, conflicts, malformed, duplicates


def is_ancestor(root, older, newer):
    """True when ``older`` is ``newer`` or one of its ancestors in this repository."""
    return subprocess.run(["git", "-C", str(root), "merge-base", "--is-ancestor", older, newer],
                          capture_output=True).returncode == 0


def sequence_problems(records):
    """REV-023 H2I-B04: the list is in the authoritative review order, so the latest disposition is the newest
    reviewer statement: pre-D-16 records first, by record number; then D-16 records in the order the reviewer posted
    them (record comment ids, which GitHub assigns in time order), each request before its own record. D-15: a D-16
    record number is a label reserved in advance and does not order the reviews (REV-014 to REV-016 were reviewed
    after REV-029, and requested together, so a request may precede the record of a review running beside it); the
    reviewed-commit ancestry check in check_reviews keeps each review of a successor of the previous one's commit."""
    problems, prev = [], None
    for r in records:
        rid = r.get("id", "")
        m = SEQUENCE_RE.search(rid)
        n = int(m.group(1)) if m else None
        if r.get("kind") == "D16":
            try:
                req, rec = int(r["request_comment_id"]), int(r["record_comment_id"])
            except (KeyError, TypeError, ValueError):
                req = rec = None
            if req is None or rec is None or req >= rec:
                problems.append(f"{rid}: its request and record comments are not in review order")
        if prev is not None:
            p_kind, p_n, p_rec = prev
            if r.get("kind") == "D16" and p_kind == "D16":
                later = rec is not None and p_rec is not None and rec > p_rec
            elif r.get("kind") == "D16":
                later = True  # the first D-16 record follows every pre-D-16 one
            elif p_kind == "D16":
                later = False  # a pre-D-16 record never follows a D-16 one
            else:
                later = n is not None and p_n is not None and n > p_n
            if not later:
                problems.append(f"{rid}: not in review order (listed after a later or unordered record)")
        prev = (r.get("kind"), n, rec if r.get("kind") == "D16" else None)
    return problems


def changed_paths(root, older, newer):
    """REV-031 R31-B01: every path added, deleted, modified or type-changed between two commits, losslessly: rename
    detection off (a file moved onto an exempt path still lists its old path) and NUL-delimited names, nothing
    stripped (a path that differs from an exempt one only by whitespace stays different). Raises on a failed diff."""
    raw = git(root, "-c", "core.quotePath=false", "diff", "--no-renames", "--no-ext-diff", "--name-only", "-z",
              older, newer)
    return [p.decode("utf-8", "surrogateescape") for p in raw.split(b"\0") if p]


def stored_body(root, commit, record_id):
    """The verbatim copy of a D-16 record at ``commit``: (header sha256, body after the header line)."""
    raw = git(root, "show", f"{commit}:docs/reviews/independent/{record_id}.md").decode("utf-8")
    header, _, body = raw.partition("\n")
    m = re.search(r"body sha256: ([0-9a-f]{64})", header)
    if not header.startswith("<!-- Stored per") or not m:
        raise AdmissionRefused(f"{record_id}: stored copy has no D-16 header")
    return m.group(1), body


def check_reviews(root, review_list, tested_commit, github):
    """Returns (records, findings) for the bundle, or raises AdmissionRefused with every problem."""
    problems, records, latest, blockers = [], [], {}, set()
    ids = [r.get("id") for r in review_list.get("records", [])]
    for rid in MANDATORY_RECORDS:
        if rid not in ids:
            problems.append(f"{rid}: required by D-15 but missing from the required-review list")
    for dup in sorted({i for i in ids if ids.count(i) > 1}):
        problems.append(f"{dup}: duplicate record id in the required-review list")
    impl, outstanding, prev_commit = None, None, None
    problems += sequence_problems(review_list.get("records", []))
    for r in review_list.get("records", []):
        rid = r.get("id", "")
        if not RECORD_ID_RE.match(rid):
            problems.append(f"{rid!r}: not a record id")
            continue
        if r.get("provenance_confirmed") is not True:
            problems.append(f"{rid}: the Owner has not confirmed that the body is the reviewer's unchanged output")
        try:
            if r.get("kind") == "PRE_D16":
                text = git(root, "show", f"{r['commit']}:{r['path']}").decode("utf-8")
                first = next((ln.strip() for ln in text.splitlines() if ln.strip()), "")
                if first.lstrip("#").strip().strip("*").strip() != rid:
                    problems.append(f"{rid}: the pinned file does not start with its record id")
                source = {"path": r["path"], "commit": r["commit"]}
            elif r.get("kind") == "D16":
                req = github.comment(r["repository"], r["request_comment_id"])
                rec = github.comment(r["repository"], r["record_comment_id"])
                where = f"github.com/{r['repository']}/pull/{int(r['pr'])}#issuecomment-"
                for c, what in ((req, "request"), (rec, "record")):
                    if where not in c["html_url"]:
                        problems.append(f"{rid}: the {what} comment is not on {r['repository']} PR #{r['pr']}")
                if req["body"].splitlines()[:1] != [f"REVIEW-REQUEST {rid}"]:
                    problems.append(f"{rid}: the request comment does not start with REVIEW-REQUEST {rid}")
                text = rec["body"]
                if text.splitlines()[:1] != [f"REVIEW-RECORD {rid}"]:
                    problems.append(f"{rid}: the record comment does not start with REVIEW-RECORD {rid}")
                commit, wanted = single_reviewed_commit(text), designated_commit(req["body"])
                if not commit or not wanted:
                    problems.append(f"{rid}: the request does not designate the record's reviewed commit")
                elif resolve_commit(root, wanted) != resolve_commit(root, commit):
                    problems.append(f"{rid}: the request designates another commit than the record reviewed")
                header_sha, body = stored_body(root, tested_commit, rid)
                if sha256(text) != header_sha or body != text:
                    problems.append(f"{rid}: the fetched record differs from the stored copy")
                source = {"repository": r["repository"], "pr": r["pr"], "request_comment_id": r["request_comment_id"],
                          "record_comment_id": r["record_comment_id"], "author": rec["author"]}
            else:
                problems.append(f"{rid}: unknown record kind")
                continue
        except (subprocess.CalledProcessError, KeyError, ValueError) as e:
            problems.append(f"{rid}: record not readable ({type(e).__name__})")
            continue
        except (AdmissionRefused, Ambiguous) as e:
            problems.append(f"{rid}: {e}")
            continue
        try:
            commit, rv_verdict = single_reviewed_commit(text), verdict(text)
        except Ambiguous as e:
            problems.append(f"{rid}: {e}")
            continue
        disp, conflicts, malformed, duplicates = dispositions(text)
        for f in sorted(conflicts):
            problems.append(f"{rid}: conflicting dispositions for {f}")
        for f in sorted(duplicates):
            problems.append(f"{rid}: duplicate row for {f}")
        for f in sorted(malformed):
            problems.append(f"{rid}: malformed disposition for {f}")
        if r.get("kind") == "D16" and commit:
            # each D-16 review is of a successor of the commit the previous one reviewed
            if prev_commit and not is_ancestor(root, prev_commit, commit):
                problems.append(f"{rid}: not in review order (its reviewed commit does not descend from the "
                                f"previous record's)")
            prev_commit = commit
        if r.get("implementation_review") is True:
            # the blockers not closed before the implementation review: it must close each one itself
            outstanding = sorted(f for f in blockers if f not in EXEMPT_FINDINGS
                                 and latest.get(f, "MISSING") != "CLOSED")
        for f, d in disp.items():
            if BLOCKER_RE.match(f):
                blockers.add(f)
            if d == "NOT REOPENED":
                # keeps an earlier state; it never establishes a closure that no earlier record made
                latest.setdefault(f, "NOT_ESTABLISHED")
                continue
            latest[f] = {"PARTIALLY_CLOSED": "PARTIALLY_CLOSED", "REOPENED": "OPEN"}.get(d, d)
        if r.get("implementation_review") is True:
            impl = (rid, commit, rv_verdict, r is review_list["records"][-1])
            for f in outstanding:
                if disp.get(f) != "CLOSED":
                    problems.append(f"{rid}: the final review does not dispose of outstanding {f}")
        records.append({"id": rid, "kind": r["kind"], "sha256": sha256(text), "reviewed_commit": commit,
                        "source": source})
    findings = {}
    # every blocking finding of every fetched record counts, listed or not (a new blocker cannot be left out)
    for f in sorted(set(review_list.get("findings", [])) | blockers):
        state = "EXEMPT" if f in EXEMPT_FINDINGS else latest.get(f, "MISSING")
        findings[f] = state
        if state not in ("CLOSED", "EXEMPT"):
            problems.append(f"{f}: latest disposition {state}")
    if impl is None or not impl[1]:
        problems.append("no implementation review record with a reviewed commit in the list")
    elif impl[2] != "APPROVE" or not impl[3]:
        problems.append(f"{impl[0]}: the implementation review must be the last record and its verdict APPROVE "
                        f"(verdict {impl[2] or 'missing'})")
    else:
        try:
            changed = changed_paths(root, impl[1], tested_commit)
        except subprocess.CalledProcessError:
            changed = ["<unknown: reviewed commit not in this repository>"]
        stray = [p for p in changed if not p.startswith(SUCCESSOR_PATHS) and p not in OWNER_CONFIG_FILES]
        if stray:
            problems.append(f"unreviewed change after {impl[0]}: {stray[:5]}")
        # REV-023 H2I-B04: the tested commit is a successor of the reviewed one, not only an equal tree
        if not is_ancestor(root, impl[1], tested_commit):
            problems.append(f"{impl[0]}: the reviewed commit {impl[1]} is not an ancestor of the tested commit")
    if problems:
        raise AdmissionRefused("; ".join(problems))
    return records, findings


def compliance_problems(event, account, project_ids):
    if not event or event.get("kind") != "DECIDE":
        return ["the latest compliance record is not a decision (missing or reopened)"]
    out = [f"{p}: {v}" for p, v in sorted(event["paths"].items()) if v not in ("PERMITTED", "NOT_USED")]
    if event["paths"].get("VERIFIER") != "PERMITTED":
        out.append("VERIFIER must be PERMITTED")
    if (event.get("google_account") or "").lower() != (account or "").lower():
        out.append("the decision names another Google account than the configured one")
    missing = sorted(set(project_ids) - set(event.get("cloud_project_ids") or []))
    if missing:
        out.append(f"the decision does not name the configured Cloud project(s) {missing}")
    return out


def build_bundle(root, review_list_path, release_record_path, state, github, account, project_ids):
    """Fetch and check everything; returns (bundle, bundle_sha256, review_list_sha256)."""
    review_raw = Path(review_list_path).read_bytes()
    review_list = json.loads(review_raw)
    release_raw = Path(release_record_path).read_bytes()
    release = json.loads(release_raw)
    problems = []
    inst, dep = state["instance"], state.get("deployment")
    if inst["data_class"] != "SYNTHETIC":
        problems.append("the instance is not SYNTHETIC")
    if not dep:
        problems.append("no deployment is recorded (tfai_deployment_record)")
    else:
        if dep["release_id"] != release.get("release_id") or dep["tested_commit"] != release.get("tested_commit"):
            problems.append("the deployed release is not the release record given")
        if (release.get("worker_release") or {}).get("src_sha256") != dep["worker_src_sha256"]:
            problems.append("the deployed Worker source is not the release record's")
        if dep["contract_digest"] != inst["contract_digest"] or dep["deploy_epoch"] != inst["deploy_epoch"]:
            problems.append("the deployment does not match the live contract digest or epoch")
    if (release.get("contract") or {}).get("tool_catalogue_digest") != inst["contract_digest"]:
        problems.append("the release record's contract digest differs from the database")
    att, drill, waiver = state.get("backup_attestation"), state.get("drill_receipt"), state.get("phase1_waiver")
    if waiver:
        # TFAI-DEC-MVP-DEV-06H H-03: the Owner's phase-1 waiver replaces the drill receipt and its attestation
        if waiver.get("instance_uid") != inst["instance_uid"] or waiver.get("decision_ref") != PHASE1_DECISION:
            problems.append("the phase-1 waiver is not this instance's DEV-06H waiver")
        att, drill = None, None
    elif not drill:
        problems.append("no recovery drill receipt (or phase-1 waiver, DEV-06H)")
    elif (drill["procedure_version"] != PROCEDURE_VERSION or drill["release_id"] != release.get("release_id")
          or drill["contract_digest"] != inst["contract_digest"] or drill["deploy_epoch"] != inst["deploy_epoch"]
          or drill.get("instance_uid") != inst["instance_uid"] or not dep or drill.get("deployment_id") != dep["id"]):
        problems.append("the drill receipt does not match the current deployment, release and procedure")
    # REV-022 H2I-B05: the attestation is the one the drill restored from, and no later one replaced it
    if not waiver and (not att or (drill and att["id"] != drill["backup_attestation_id"])
                       or not att.get("latest_of_company")):
        problems.append("the drill's backup attestation is missing or no longer the latest of the drill company")
    problems += compliance_problems(state.get("compliance"), account, project_ids)
    try:
        records, findings = check_reviews(root, review_list, release.get("tested_commit", ""), github)
    except AdmissionRefused as e:
        problems.append(str(e))
        records, findings = [], {}
    if problems:
        raise AdmissionRefused("; ".join(problems))
    bundle = {"review_list_sha256": sha256(review_raw), "records": records, "findings": findings,
              "release_record_sha256": sha256(release_raw), "release_id": release["release_id"],
              "deployment_id": dep["id"], "instance": inst, "backup_attestation": att,
              "drill_receipt_id": drill["id"] if drill else None, "compliance_event_id": state["compliance"]["id"]}
    if waiver:
        bundle["phase1_waiver"] = waiver
    return bundle, sha256(canonical(bundle)), sha256(review_raw)
