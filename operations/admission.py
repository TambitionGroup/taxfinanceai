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
EXEMPT_FINDINGS = {"H2-B06": "D-12 Owner risk acceptance (conversation approval)"}  # fixed by Owner decision, not config
SUCCESSOR_PATHS = ("evidence/", "release/", "docs/reviews/")
RECORD_ID_RE = re.compile(r"^TFAI-[A-Z0-9-]+$")
FINDING_RE = re.compile(r"^[A-Z0-9][A-Z0-9-]*-[BN][0-9]+$")
DISPOSITIONS = ("PARTIALLY_CLOSED", "NOT REOPENED", "REOPENED", "CLOSED", "OPEN")
COMMIT_ROW_RE = re.compile(r"^\|?\s*Commit reviewed\s*(?:\||\t)\s*`?([0-9a-f]{7,40})", re.M)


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


def names_commit(text, commit):
    """The request names the reviewed commit, in full or abbreviated (at least 7 hex digits)."""
    return bool(commit) and any(commit.startswith(t) for t in re.findall(r"(?<![0-9a-f])[0-9a-f]{7,40}(?![0-9a-f])", text))


def dispositions(text):
    """{finding: disposition} from the finding tables of one record; a finding with two different dispositions
    in one record is a conflict."""
    out, conflicts = {}, set()
    for line in text.splitlines():
        cells = [c.strip().strip("*`") for c in re.split(r"\||\t", line.strip().strip("|"))]
        if len(cells) < 2 or not FINDING_RE.match(cells[0]):
            continue
        disp = next((d for d in DISPOSITIONS if cells[1].upper().startswith(d)), None)
        if disp is None:
            continue
        if cells[0] in out and out[cells[0]] != disp:
            conflicts.add(cells[0])
        out[cells[0]] = disp
    return out, conflicts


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
    problems, records, latest = [], [], {}
    ids = [r.get("id") for r in review_list.get("records", [])]
    for dup in sorted({i for i in ids if ids.count(i) > 1}):
        problems.append(f"{dup}: duplicate record id in the required-review list")
    impl = None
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
                commit = reviewed_commit(text)
                if not names_commit(req["body"], commit):
                    problems.append(f"{rid}: the request does not name the record's reviewed commit")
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
        except AdmissionRefused as e:
            problems.append(f"{rid}: {e}")
            continue
        commit = reviewed_commit(text)
        disp, conflicts = dispositions(text)
        for f in sorted(conflicts):
            problems.append(f"{rid}: conflicting dispositions for {f}")
        for f, d in disp.items():
            if d == "NOT REOPENED" and f in latest:
                continue
            latest[f] = {"PARTIALLY_CLOSED": "PARTIALLY_CLOSED", "REOPENED": "OPEN", "NOT REOPENED": "CLOSED"}.get(d, d)
        if r.get("implementation_review") is True:
            impl = (rid, commit)
        records.append({"id": rid, "kind": r["kind"], "sha256": sha256(text), "reviewed_commit": commit,
                        "source": source})
    findings = {}
    for f in review_list.get("findings", []):
        state = "EXEMPT" if f in EXEMPT_FINDINGS else latest.get(f, "MISSING")
        findings[f] = state
        if state not in ("CLOSED", "EXEMPT"):
            problems.append(f"{f}: latest disposition {state}")
    if impl is None or not impl[1]:
        problems.append("no implementation review record with a reviewed commit in the list")
    else:
        try:
            changed = [p for p in git(root, "diff", "--name-only", impl[1], tested_commit).decode().splitlines() if p]
        except subprocess.CalledProcessError:
            changed = ["<unknown: reviewed commit not in this repository>"]
        stray = [p for p in changed if not p.startswith(SUCCESSOR_PATHS)]
        if stray:
            problems.append(f"unreviewed change after {impl[0]}: {stray[:5]}")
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
    att, drill = state.get("backup_attestation"), state.get("drill_receipt")
    if not att:
        problems.append("no independent backup attestation")
    if not drill:
        problems.append("no recovery drill receipt")
    elif (drill["procedure_version"] != PROCEDURE_VERSION or drill["release_id"] != release.get("release_id")
          or drill["contract_digest"] != inst["contract_digest"] or drill["deploy_epoch"] != inst["deploy_epoch"]):
        problems.append("the drill receipt does not match the current release and procedure")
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
              "drill_receipt_id": drill["id"], "compliance_event_id": state["compliance"]["id"]}
    return bundle, sha256(canonical(bundle)), sha256(review_raw)
