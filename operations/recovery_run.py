"""The recovery runbook after the restore, and its drill (WP-09b; TFAI-BDR-S3-001 §11 steps 12 to 17, §12; OPS-003, NFR-006,
NFR-015). operations/recover.py restores a set (steps 1 to 11); the functions here run the checks of the later steps on the
restored database (TFAI_RECOVER_TARGET_URL, as tfai_migrator) and keep the drill file:

  TFAI-RECOVERY-DRILL-1    one JSON file on the recovery workstation: the set, when the recovery started, and for every step its
                           state, times and result. A step that failed stays in it until it is run again. With all of steps 1
                           to 17 passed it is closed with the measured RPO and RTO and written beside the set as
                           <set>.RESTORE_VERIFIED.json
  TFAI-RECOVERY-BEFORE-1   what the installation in use says before the loss: the results and the lineage of sampled
                           transactions, by ids and hashes. Step 14 compares the restored database with it

The files hold ids, hashes, counts and times: no name, no description, no amount and no secret."""
import datetime
import hashlib
import json
import re
from pathlib import Path

import psycopg

from operations import recover
from operations.recover import RecoverError

DRILL_FORMAT = "TFAI-RECOVERY-DRILL-1"
BEFORE_FORMAT = "TFAI-RECOVERY-BEFORE-1"
STEPS = {1: "Locate the sets", 2: "Select the recovery point", 3: "Verify the marker and the manifest", 4: "Verify the files and checksums",
         5: "Decrypt offline", 6: "Verify the plaintext", 7: "Fresh isolated database", 8: "Matching schema", 9: "Restore",
         10: "Sequences, constraints, triggers, row level security", 11: "Sessions, credentials and connections reset",
         12: "Deployment configuration", 13: "References to the originals", 14: "Balances, lineage, decisions, reconciliations",
         15: "Unresolved outside operations", 16: "Intake replay", 17: "Release of the companies"}
SAMPLE = 20                                   # NFR-006
RPO_HOURS, RTO_WORKING_DAYS = 24, 2           # OPS-003
# the Worker secrets of worker/wrangler.toml without which the installation does not work; SIN_KEY only where a number is stored
SECRETS = ("BACKUP_DATABASE_URL", "DATABASE_URL", "GOOGLE_CLIENT_ID", "GOOGLE_CLIENT_SECRET", "TFAI_CHANNEL_KEY")
POINTERS = re.compile(r"\.(gdoc|gsheet|gslides|gform|gdraw|gmap|gsite|glink)$", re.I)  # a synced Google document: no bytes
SKIP = re.compile(r"^(\.|~\$|desktop\.ini$|Thumbs\.db$)", re.I)


def now():
    return datetime.datetime.now(datetime.timezone.utc)


def stamp(t):
    return t.astimezone(datetime.timezone.utc).isoformat(timespec="milliseconds").replace("+00:00", "Z")


def when(text, what="time"):
    try:
        t = datetime.datetime.fromisoformat(str(text).strip().replace("Z", "+00:00"))
    except ValueError:
        t = None
    if t is None or t.tzinfo is None:
        raise RecoverError(f"E-RECOVER-TIME: {what} needs a date, a time and an offset, like 2027-01-31T21:00:00-05:00")
    return t


# ---------------------------------------------------------------------------------------------- the drill file
class Drill:
    """The drill file. Without a path nothing is kept and every step runs the same."""

    def __init__(self, path=None):
        self.path = Path(path) if path else None
        self.rec = None
        self.t0 = now()
        if self.path is None:
            return
        try:
            self.rec = json.loads(self.path.read_bytes())
        except FileNotFoundError:
            raise RecoverError(f"E-RECOVER-DRILL: no drill file {self.path}; it is made by choose") from None
        except (OSError, ValueError):
            raise RecoverError(f"E-RECOVER-DRILL: {self.path} is not readable") from None
        if not isinstance(self.rec, dict) or self.rec.get("format") != DRILL_FORMAT:
            raise RecoverError(f"E-RECOVER-DRILL: {self.path} is not a drill file")
        if "result" in self.rec:
            raise RecoverError("E-RECOVER-DRILL: this drill is closed")

    def __bool__(self):
        return self.rec is not None

    def require_set(self, set_id, manifest_sha256=None):
        if self and (self.rec["set_id"] != set_id or manifest_sha256 not in (None, self.rec["manifest_sha256"])):
            raise RecoverError(f"E-RECOVER-SET: the drill is for set {self.rec['set_id']}")

    def step(self, numbers, state, detail=None):
        """Record steps that ended now and began when the step before them ended."""
        if not self:
            return
        t1 = now()
        for n in numbers:
            old = self.rec["steps"].get(str(n), {})
            self.rec["steps"][str(n)] = {"name": STEPS[n], "state": state, "started_at": stamp(self.t0), "finished_at": stamp(t1),
                                         "seconds": round((t1 - self.t0).total_seconds(), 3), "attempts": old.get("attempts", 0) + 1,
                                         **({"detail": detail} if detail is not None else {})}
        self.t0 = t1
        self.save()

    def save(self):
        tmp = self.path.with_name(self.path.name + ".tmp")
        tmp.write_text(json.dumps(self.rec, indent=1, sort_keys=True) + "\n", encoding="utf-8")
        tmp.replace(self.path)


def choose(folder, path, at=None, set_ref=None, kind="DRILL", by=""):
    """Steps 1 and 2. The recovery point: the newest RESTORE_VERIFIED set at or before ``at``, else the newest complete one; or the
    set the Operator names. The answer names the newest complete set too, so a later one that no drill has proven is seen."""
    path = Path(path)
    if path.exists():
        raise RecoverError(f"E-RECOVER-DRILL: {path} exists; a new recovery gets a new file")
    if not re.match(r"^[^\x00-\x1f]{1,80}$", by or ""):
        raise RecoverError("E-RECOVER-DRILL: --by is required: who runs it (1 to 80 characters)")
    t0 = now()
    limit = when(at, "--at") if at else None
    sets = [s for s in recover.list_sets(folder) if s["state"] == "COMPLETE"]
    if not sets:
        raise RecoverError("E-RECOVER-SET: no complete set")
    fit = [s for s in sets if limit is None or when(s["created_at"], "the manifest") <= limit]
    if set_ref:
        sid = recover.set_dir(folder, set_ref)[1]
        fit = [s for s in sets if s["set_id"] == sid]
    if not fit:
        raise RecoverError("E-RECOVER-SET: no complete set at or before that time")
    pick = next((s for s in fit if s["restore_verified"]), fit[0])
    s = recover.read_set(folder, pick["set_id"])
    d = Drill()
    d.path, d.t0 = path, t0
    d.rec = {"format": DRILL_FORMAT, "kind": kind, "by": by, "started_at": stamp(t0), "set_id": pick["set_id"],
             "manifest_sha256": s["manifest_sha256"], "set_created_at": pick["created_at"],
             "source_instance_uid": s["manifest"]["instance"]["instance_uid"], "schema_head": pick["schema_head"],
             "size": {k: pick[k] for k in ("part_count", "cipher_bytes", "rows")}, "steps": {}}
    d.step([1, 2], "PASSED", {"complete_sets": len(sets), "newest": {k: fit[0][k] for k in ("set_id", "created_at", "restore_verified")}})
    return {k: v for k, v in d.rec.items() if k != "steps"} | {"newest": d.rec["steps"]["1"]["detail"]["newest"]}


# ---------------------------------------------------------------------------------------------- the restored database
def ask(cur, sql, args=()):
    cur.execute(sql, list(args))
    val = cur.fetchone()[0]
    return json.loads(val) if isinstance(val, str) else val  # the Operator connection answers JSON as text


class Target:
    """The restored database, read as tfai_migrator in one read-only transaction."""

    def __init__(self, drill):
        self.drill = drill

    def __enter__(self):
        self.db = psycopg.connect(recover.target_url(), autocommit=False)
        self.db.read_only = True
        self.cur = self.db.cursor()
        try:
            self.cur.execute("SET TimeZone TO 'UTC'")
            self.config = ask(self.cur, "SELECT public.tfai_op_recovery_config()")
            self.config["backup_key"] = ask(self.cur, "SELECT EXISTS (SELECT 1 FROM tfai_bk.backup_key WHERE active)")
        except psycopg.Error as exc:
            self.db.close()
            raise RecoverError(recover._k3_error(exc)) from None
        inst = self.config["instance"] or {}
        # after the release of the last company the mode is NORMAL again: step 17 and the later ones still read it
        if not (inst.get("restored_at") and inst.get("backup_id")):
            self.db.close()
            raise RecoverError("E-RECOVER-TARGET: the target database is not a restored installation")
        if self.drill and inst["backup_id"] != self.drill.rec["set_id"]:
            self.db.close()
            raise RecoverError(f"E-RECOVER-SET: the target was restored from {inst['backup_id']}, the drill is for "
                               f"{self.drill.rec['set_id']}")
        return self

    def __exit__(self, kind, exc, tb):
        self.db.close()
        if kind and issubclass(kind, psycopg.Error):
            raise RecoverError(recover._k3_error(exc)) from None

    def companies(self):
        return [c["company_id"] for c in self.config["companies"]]


def config(t, secrets=(), sin_key_files=()):
    """Step 12. The database shows what it holds: the channel key, the user's identity, the agent, the public key
    of the next backups. The Worker's secrets cannot be read back: the Operator names the ones set. The key of the social insurance numbers is compared by its mark."""
    c = t.config
    need = SECRETS + (("SIN_KEY",) if c["sin_keys"] else ())
    missing = [f"secret {n}" for n in need if n not in secrets]
    missing += [w for w, ok in (("channel key (tfai_channel_key)", c["channel_key"]), ("Google identity (tfai_identity_bind)", c["identities"]),
                                ("agent (tfai_bk agent-register)", c["agents"]), ("backup key (tfai_bk key-register)", c["backup_key"])) if not ok]
    marks = set()
    for f in sin_key_files:
        text = Path(f).read_text(encoding="ascii").strip().lower()
        if not re.match(r"^[0-9a-f]{64}$", text):
            raise RecoverError("E-RECOVER-KEY: the SIN key file does not hold 64 hexadecimal digits")
        marks.add(hashlib.sha256(f"tfai-sin-key:{text}".encode()).hexdigest()[:16])
    missing += [f"the key of the stored social insurance numbers, mark {m} (--sin-key-file)" for m in c["sin_keys"] if m not in marks]
    # a frozen company takes no binding: the user binds the agent to it after its release
    later = [x["company_id"] for x in c["companies"] if not x["agent"]]
    return not missing, {"missing": missing, "bind_the_agent_after_release": later, "deploy_epoch": c["instance"]["deploy_epoch"],
                         "schema_head": c["instance"]["schema_head"]}


def references(t):
    """Step 13, from the restore sweep of each company (tfai_source_sweep --restore). Every company needs a complete one; a missing
    or changed original is listed, and its company stays open."""
    rows = ask(t.cur, "SELECT public.tfai_op_recovery_references()")
    left = [r["company_id"] for r in rows if not r["complete"]]
    return not left and len(rows) == len(t.companies()), {
        "without_a_complete_sweep": left, "sources": sum(r["sources"] for r in rows),
        "problems": {r["company_id"]: r["problems"] for r in rows if r["problems"]}, "open": [r["company_id"] for r in rows if r["problems"]]}


def before(cur, instance_uid):
    """TFAI-RECOVERY-BEFORE-1 of the installation in use: taken right after the backup set, before the loss."""
    ids = [c["company_id"] for c in ask(cur, "SELECT public.tfai_op_recovery_companies()")]
    return {"format": BEFORE_FORMAT, "taken_at": stamp(now()), "instance_uid": instance_uid,
            "companies": {c: {"state": ask(cur, "SELECT public.tfai_op_recovery_compute(%s)", [c])["state"],
                              "lineage": ask(cur, "SELECT public.tfai_op_recovery_lineage(%s, %s)", [c, SAMPLE])} for c in ids}}


def _before(path):
    try:
        b = json.loads(Path(path).read_bytes())
        if b["format"] == BEFORE_FORMAT and all(isinstance(v["lineage"], list) for v in b["companies"].values()):
            return b
    except (OSError, ValueError, KeyError, TypeError, AttributeError):
        pass
    raise RecoverError(f"E-RECOVER-BEFORE: {path} is not a record of the installation before the loss")


def compute(t, before_file=None):
    """Step 14: every balance, approval, report and reconciliation input computed again, and the lineage of the sampled transactions,
    compared with the record made before the loss when there is one."""
    b = _before(before_file) if before_file else None
    if b and t.drill and b["instance_uid"] != t.drill.rec["source_instance_uid"]:
        raise RecoverError("E-RECOVER-BEFORE: the record is of another installation")
    out, bad = {}, []
    for c in t.companies():
        r = ask(t.cur, "SELECT public.tfai_op_recovery_compute(%s)", [c])
        parts = ("statements", "approvals", "reports", "reconciliations")
        row = {"checked": {k: r[k]["checked"] for k in parts}, "different": {k: r[k]["different"] for k in parts if r[k]["different"]}}
        was = b["companies"].get(c) if b else None
        if was:
            chain = ask(t.cur, "SELECT public.tfai_op_recovery_lineage(%s, %s, %s::uuid[])",
                        [c, SAMPLE, [x["transaction_id"] for x in was["lineage"]]])
        else:
            chain = ask(t.cur, "SELECT public.tfai_op_recovery_lineage(%s, %s)", [c, SAMPLE])
        broken = [x["transaction_id"] for x in chain if x["source"]["integrity"] != "VERIFIED" or not x["source"]["sha256"]
                  or any(a["content_sha256"] != v["content_sha256"] for v in x["proposals"] for a in v["approvals"])]
        if was:
            got = {x["transaction_id"]: x for x in chain}
            broken += [x["transaction_id"] for x in was["lineage"] if got.get(x["transaction_id"]) != x and x["transaction_id"] not in broken]
            row["different"] |= {f"{k}_state": d for k in ("statements", "reconciliations")
                                 if (d := sorted(i for i in was["state"][k].keys() | r["state"][k].keys()
                                                 if was["state"][k].get(i) != r["state"][k].get(i)))}
        row["lineage"] = {"sampled": len(chain), "approved": sum(x["approved"] for x in chain),
                          "sha256": hashlib.sha256(json.dumps(chain, sort_keys=True).encode()).hexdigest(), "different": broken}
        out[c] = row
        if row["different"] or broken:
            bad.append(c)
    lost = sorted(set(b["companies"]) - set(out)) if b else []
    return not bad and not lost, {"compared_with_the_record_before": bool(b), "companies": out, "open": bad, "missing_companies": lost}


def outside(t):
    """Step 15: a list, never a failure. A company with an unknown outcome stays open until the user has looked in the ledger or bank."""
    rows = {c: ask(t.cur, "SELECT public.tfai_op_recovery_open(%s)", [c]) for c in t.companies()}
    rows = {c: {k: v for k, v in r.items() if k != "company_id" and v} for c, r in rows.items()}
    return True, {"companies": {c: r for c, r in rows.items() if r}, "open": [c for c, r in rows.items() if r.get("ledger") or r.get("operations")]}


def intake(t, inboxes):
    """Step 16, a dry run: the bytes of every file in the local copy of an Inbox against the restored sources. ``inboxes``:
    {company id: folder}. Every company with a registered Inbox needs one."""
    # a company in the Drive of the platform has no Inbox folder: its files came through the website and are known by their records
    want = {x["company_id"] for x in t.config["companies"] if "INBOX" in x["folders"] and not x["store"]}
    inboxes = {recover._company(c): Path(d) for c, d in inboxes.items()}
    unknown = sorted(set(inboxes) - set(t.companies()))
    if unknown:
        raise RecoverError(f"E-BK-COMPANY: {unknown} not in the restored database")
    out, dup = {}, []
    for c in t.companies():
        files, native = [], 0
        root = inboxes.get(c)
        if root is not None:
            if not root.is_dir():
                raise RecoverError(f"E-RECOVER-INTAKE: {root} is not a folder")
            for p in sorted(root.rglob("*")):
                if not p.is_file() or any(SKIP.match(x) for x in p.relative_to(root).parts):
                    continue
                if POINTERS.search(p.name):
                    native += 1
                    continue
                h = hashlib.sha256()
                with p.open("rb") as fh:
                    while chunk := fh.read(1 << 20):
                        h.update(chunk)
                files.append({"sha256": h.hexdigest()})
        r = ask(t.cur, "SELECT public.tfai_op_recovery_intake(%s, %s::jsonb)", [c, json.dumps({"files": files})])
        n = sum(f["outcome"] == "ALREADY_REGISTERED" for f in r["files"])
        out[c] = {"files": len(files), "already_registered": n, "new": len(files) - n, "google_documents_not_read": native, "duplicates": r["duplicates"]}
        if r["duplicates"]:
            dup.append(c)
    left = sorted(want - set(inboxes))
    return not dup and not left, {"companies": out, "without_an_inbox": left, "open": dup}


def release(drill):
    """Step 17 for the companies without an outside ledger (tfai_op_restore_release): every file was looked at and nothing approved waits to be
    entered elsewhere. A company that step 14, 15 or 16 left open stays frozen; a missing original alone (step 13) is no reason."""
    steps = drill.rec["steps"] if drill else {}
    skip = sorted({c for n in ("14", "15", "16") for c in steps.get(n, {}).get("detail", {}).get("open", [])})
    with Target(drill):  # the right database: refused otherwise
        pass
    try:
        with psycopg.connect(recover.target_url()) as db, db.cursor() as cur:
            return ask(cur, "SELECT public.tfai_op_restore_release(%s::jsonb)", [json.dumps({"skip": skip})])
    except psycopg.Error as exc:
        raise RecoverError(recover._k3_error(exc)) from None


def companies(t):
    """Step 17: at least one company released, and every other one kept frozen for a reason that the steps before found."""
    rows = ask(t.cur, "SELECT public.tfai_op_recovery_companies()")
    steps = t.drill.rec["steps"] if t.drill else {}
    why = {}
    for n in ("13", "14", "15", "16"):
        for c in steps.get(n, {}).get("detail", {}).get("open", []):
            why.setdefault(c, []).append(int(n))
    released = [r["company_id"] for r in rows if r["state"] == "RELEASED"]
    frozen = {r["company_id"]: why.get(r["company_id"], []) for r in rows if r["state"] != "RELEASED"}
    unexplained = [c for c, w in frozen.items() if not w]
    return bool(released) and not unexplained, {"released": released, "frozen_because_of_steps": frozen, "frozen_without_a_reason": unexplained}


def run(drill, number, check, *args):
    """One check as one step of the drill: (passed, result). A failed step is kept too."""
    try:
        with Target(drill) as t:
            ok, detail = check(t, *args)
    except RecoverError as exc:
        drill.step([number], "FAILED", {"error": str(exc)})
        raise
    drill.step([number], "PASSED" if ok else "FAILED", detail)
    return ok, detail


# ---------------------------------------------------------------------------------------------- the end of the drill
def deadline(start, days):
    """The same time ``days`` working days later (Monday to Friday; holidays are not known here)."""
    t = start
    while days:
        t += datetime.timedelta(days=1)
        days -= t.weekday() < 5
    return t


def finish(drill, folder, lost_at=None):
    """§12: RPO is the age of the restored point at the loss, RTO the time from the start to the end of step 17. The record beside
    the set is written only when every step passed."""
    steps = drill.rec["steps"]
    left = [n for n in STEPS if steps.get(str(n), {}).get("state") != "PASSED"]
    if left:
        raise RecoverError(f"E-RECOVER-DRILL: not passed: steps {', '.join(map(str, left))}; the drill file is kept")
    order = [(n, when(steps[str(n)]["finished_at"])) for n in STEPS]
    if any(order[16][1] < t for _, t in order[:16]):
        raise RecoverError("E-RECOVER-DRILL: a step was run again after the release of the companies; run step 17 (companies) again")
    s = recover.read_set(folder, drill.rec["set_id"])
    drill.require_set(s["set_id"], s["manifest_sha256"])
    start, end = when(drill.rec["started_at"]), order[16][1]
    lost = when(lost_at, "--lost-at") if lost_at else start
    point = when(drill.rec["set_created_at"])
    if lost < point:
        raise RecoverError("E-RECOVER-TIME: the loss is before the recovery point")
    rpo, rto = (lost - point).total_seconds(), (end - start).total_seconds()
    rec = dict(drill.rec, result="PASSED", closed_at=stamp(now()), measured={
        "lost_at": stamp(lost), "rpo_seconds": round(rpo), "rpo_target_hours": RPO_HOURS, "rpo_met": rpo <= RPO_HOURS * 3600,
        "rto_seconds": round(rto), "rto_target_working_days": RTO_WORKING_DAYS, "rto_met": end <= deadline(start, RTO_WORKING_DAYS)})
    out = s["dir"] / f"{s['set_id']}{recover.VERIFIED_SUFFIX}"
    out.write_text(json.dumps(rec, indent=1, sort_keys=True) + "\n", encoding="utf-8")
    drill.rec = rec
    drill.save()
    return rec | {"file": str(out)}
