"""Production update 1 (0c11ea8 to cf7cb65, schema head 36 to 44): steps 1 to 6 of
release/R1/TFAI_R1_Update1_Deployment_Plan.md (TFAI-DEPLOY-R1-002). Run by the Owner, on the Owner's workstation, only after
the Owner's authorization of the plan (gate U-5):

    prepare   steps 1 to 3: checkout, Worker configuration, build, read-only checks. Production is not changed. Repeatable
    update    steps 4 and 5: release/upgrade.sh with the retained branch made while it waits under the fence, then the Worker.
              Starts only after the typed word UPDATE, outside the hours of the nightly backup
    text      step 6: a new compliance decision, equal to the last one except the text on disconnection, after the word PERMIT

The two database passwords come from the environment (update1.sh asks for them). The output holds codes, counts and states: no
password, host, link or id. Nothing is rolled back here: a failure stops, and the Owner decides (plan section 5)."""
import datetime
import json
import os
import re
import subprocess
import sys
import tomllib
import urllib.parse
from pathlib import Path
from zoneinfo import ZoneInfo

RELEASE, OLD = "cf7cb6597869fce9fc0e6dfa4d4b0a0aa94acce5", "0c11ea87ce2d53dab39f4a35153b8ff369bc53b7"
HEAD, OLD_HEAD = 44, 36
BRANCH = "pre-r1-update-1"
BRANCH_LIMIT = 10  # Neon Free plan, branches per project (https://neon.com/docs/introduction/plans, read 2026-12-22)
HOME = Path.home()
R0, R1, U1 = HOME / "taxfinanceai", HOME / "tfai-r1", HOME / "tfai-r1u1"
OLD_STATE, STATE = HOME / ".tfai-r1", HOME / ".tfai-r1u1"  # keys and Neon project of the first deployment; this update
UPGRADE = STATE / "upgrade"
CONFIG, BUILD = U1 / "worker" / "wrangler.production.toml", STATE / "worker-build"
E = os.environ

DISCONNECTION = (
    "Recording a compliance decision disconnects nothing by itself; the Owner disconnects each Google access path: the "
    "assistant's own Google Drive connector at its host (Claude or ChatGPT) and in the Google account; the verifier and "
    "writer credentials in the Google account, and then their refresh tokens on the Owner's computer, which the Owner "
    "deletes; the intake agent by revoking it in TaxFinanceAI and its grant in the Google account. A disconnected path "
    "gives TaxFinanceAI nothing more, and nothing is erased automatically at that moment. The files stay in the Owner's "
    "Google Drive. Kept as accounting records for the statutory retention: values that an assistant read through its "
    "connector and the Owner confirmed, with the source hashes, and the verified records. Kept until the Owner's reset, "
    "archive or delete command: values not confirmed (they stay marked as unconfirmed), file names and ids, hashes, and the"
    " masked text of CSV and text files. Encrypted backup sets that hold these data stay until their rotation. TaxFinanceAI"
    " keeps no Google technical information (embeddings, indexes, profiles). What an AI provider keeps of its own chats "
    "follows that provider's terms; TaxFinanceAI neither controls nor checks it.")


def clean(text):
    for k in ("TFAI_DB_HOST", "TFAI_DB_PASSWORD", "TFAI_OPERATOR_DB_PASSWORD", "TFAI_SECRET_KEY"):
        if E.get(k):
            text = text.replace(E[k], "***")
    text = re.sub(r"https?://\S+|postgres(ql)?://\S+", "<url>", text)
    text = re.sub(r"\S+\.neon\.tech|\S+\.workers\.dev|\b(br|ep)-[a-z0-9-]+", "<host>", text)
    return re.sub(r"[0-9a-f]{8}-[0-9a-f-]{27}|\b[0-9a-f]{32}\b", "<id>", text)


def stop(text):
    sys.exit("U1_FAILED: " + clean(text))


def ok(text):
    print("OK   " + clean(text), flush=True)


def need(cond, text, why=None):
    ok(text) if cond else stop(why or text)


def run(*cmd, cwd=None, check=True, env=None):
    r = subprocess.run([str(c) for c in cmd], cwd=cwd, env=env, stdin=subprocess.DEVNULL, capture_output=True, text=True)
    if check and r.returncode:
        tail = "\n".join((r.stderr.strip() or r.stdout.strip()).splitlines()[-6:])
        stop(f"{Path(str(cmd[0])).name} {cmd[1] if len(cmd) > 1 else ''} ended with exit {r.returncode}: {tail[-900:]}")
    return r


def backup_login():
    """The inventory and the archive read through the Operator's own login (release/upgrade.md P-6): prepare needs it too."""
    pw = urllib.parse.quote(E["TFAI_OPERATOR_DB_PASSWORD"], safe="")
    E["TFAI_BACKUP_DB_URL"] = (f"postgresql://tfai_migrator:{pw}@{E['TFAI_DB_HOST']}:{E['TFAI_DB_PORT']}/{E['TFAI_DB_NAME']}"
                               f"?sslmode={E.get('PGSSLMODE') or 'require'}")


def manage(*args, check=True):
    return run(sys.executable, "manage.py", *args, cwd=U1, check=check)


def neon(*args):
    out = run("npx", "--yes", "neonctl", *args, "--project-id", (OLD_STATE / "neon_project").read_text().strip(), "--output", "json").stdout
    return json.loads(out)


def branches():
    b = neon("branches", "list")
    return b.get("branches", b) if isinstance(b, dict) else b


def contract():
    return json.loads(manage("tfai_contract").stdout.strip().splitlines()[-1])


def origin():
    return tomllib.loads(CONFIG.read_text(encoding="utf-8"))["vars"]["PUBLIC_ORIGIN"]


def healthz():
    r = run("curl", "-s", "--max-time", "20", origin() + "/healthz", check=False)
    try:
        return json.loads(r.stdout)
    except ValueError:
        return {}


def night(now=None):
    """The nightly backup starts between 02:00 and 03:00 Toronto time; no update from 01:30 to 04:00."""
    t = (now or datetime.datetime.now(datetime.timezone.utc)).astimezone(ZoneInfo("America/Toronto"))
    return (1, 30) <= (t.hour, t.minute) < (4, 0)


# ------------------------------------------------------------------------------------------------------- steps 1 to 3
def prepare():
    if (UPGRADE / "steps.log").exists():
        stop("an update was already started (its directory exists); nothing was changed")
    run("git", "fetch", "-q", "origin", "main", cwd=R0)
    if not U1.exists():
        run("git", "worktree", "add", "-q", "--detach", U1, RELEASE, cwd=R0)
    need(run("git", "rev-parse", "HEAD", cwd=U1).stdout.strip() == RELEASE, f"checkout of the release {RELEASE[:7]}")
    need(run("git", "status", "--porcelain", "--untracked-files=no", cwd=U1).stdout == "", "the release checkout is unchanged")
    need(run("git", "rev-parse", "HEAD", cwd=R1).stdout.strip() == OLD, "the checkout for a rollback is 0c11ea8")

    text = (R1 / "worker" / "wrangler.production.toml").read_text(encoding="utf-8")
    old = tomllib.loads(text)
    release = tomllib.loads((U1 / "worker" / "wrangler.toml").read_text(encoding="utf-8"))
    need(set(old["vars"]) == set(release["vars"]) and set(old) == set(release), "the Worker configuration has the same keys as before")
    for k in ("SCHEMA_HEAD_MIN", "SCHEMA_HEAD_MAX"):
        text, n = re.subn(rf'(?m)^{k} = "{OLD_HEAD}"', f'{k} = "{HEAD}"', text)
        need(n == 1, f"{k} = {HEAD}")
    CONFIG.write_text(text, encoding="utf-8")
    run("npm", "ci", "--ignore-scripts", cwd=U1 / "worker")
    run("npx", "--yes", "wrangler", "deploy", "--dry-run", "--config", CONFIG.name, "--outdir", BUILD, cwd=U1 / "worker")
    out = run(sys.executable, "release/worker_config.py", "check", "--config", CONFIG, "--data-class", "REAL", "--build", BUILD, cwd=U1)
    need("WORKER_CONFIG_OK" in out.stdout, "WORKER_CONFIG_OK")
    listed = run("npx", "--yes", "wrangler", "deployments", "list", "--config", CONFIG.name, cwd=U1 / "worker").stdout
    (STATE / "deployments_before.txt").write_text(listed, encoding="utf-8")
    need(re.search(r"[0-9a-f]{8}-[0-9a-f]{4}-", listed), "Worker versions listed for a rollback")

    c = contract()
    need((c["schema_head"], c["data_class"], c["mode"]) == (OLD_HEAD, "REAL", "NORMAL"),
         f"database: schema_head {c['schema_head']}, data_class {c['data_class']}, mode {c['mode']}")
    (STATE / "contract_before.json").write_text(json.dumps(c), encoding="utf-8")
    need('"OK"' in manage("tfai_upgrade_migrate", "--users").stdout, "one active account")
    inv = json.loads(manage("tfai_upgrade_migrate", "--inventory", "--expect-companies", "1").stdout.strip().splitlines()[-1])
    need(inv["result"] == "OK", f"inventory: {inv['companies']} company, {inv['business_rows_total']} business rows")
    h = healthz()
    need(h.get("ok") is True and h.get("schema_head") == OLD_HEAD, "the Worker answers with schema head 36")

    owner = run("npx", "--yes", "neonctl", "connection-string", "--project-id", (OLD_STATE / "neon_project").read_text().strip(),
                "--database-name", E["TFAI_DB_NAME"], "--role-name", "neondb_owner").stdout
    ep = re.search(r"@([^./:]+)", owner)
    need(ep and ep[1].removesuffix("-pooler") == E["TFAI_DB_HOST"].split(".")[0].removesuffix("-pooler"),
         "the Neon project is the one of the production database")
    b = branches()
    prod = [x for x in b if x.get("default")]
    need(len(prod) == 1, f"one production branch, {len(b)} branches in the project")
    need(not any(x["name"] == BRANCH for x in b), f"no branch {BRANCH} exists yet")
    # REL-R1-UPD-006: one place for the retained branch, one for the branch a rollback preserves (plan R-2)
    need(len(b) <= BRANCH_LIMIT - 2, "two free branch places: the retained branch and the one a rollback preserves",
         f"{len(b)} of {BRANCH_LIMIT} branches are in use: the update needs two free places (the retained branch, and the one a "
         "rollback preserves). Nothing was changed")
    (STATE / "prod_branch.json").write_text(json.dumps({"id": prod[0]["id"]}), encoding="utf-8")
    for tool in ("age", "age-keygen", "git", "curl"):
        run("sh", "-c", f"command -v {tool}")
    need((OLD_STATE / "age.key").is_file(), "the age key of the first deployment is present")
    print("U1_READY: production was not changed")


# ------------------------------------------------------------------------------------------------------- steps 4 and 5
def make_branch(waiting_since):
    """The retained branch, made while upgrade.sh waits under the fence, and the four checks of the plan (step 4)."""
    prod = json.loads((STATE / "prod_branch.json").read_text(encoding="utf-8"))["id"]
    if any(x["name"] == BRANCH for x in branches()):
        return "a branch of this name already exists"
    new = neon("branches", "create", "--name", BRANCH, "--parent", prod, "--no-compute")
    new = new.get("branch", new)
    got = neon("branches", "get", BRANCH)
    got = got.get("branch", got)
    made = datetime.datetime.fromisoformat(got["created_at"].replace("Z", "+00:00")).timestamp()
    checks = {"created in this attempt": bool(new.get("id")), "same branch id": got.get("id") == new.get("id"),
              "parent is the production branch": got.get("parent_id") == prod, "created after the wait began": made >= int(waiting_since)}
    for k, v in checks.items():
        print(("OK   " if v else "FAIL ") + "retained branch: " + k, flush=True)
    return None if all(checks.values()) else "a check of the retained branch failed"


def upgrade():
    key = OLD_STATE / "age.key"
    env = dict(E, TFAI_PYTHON=sys.executable, TFAI_UPGRADE_DIR=str(UPGRADE), TFAI_UPGRADE_EXPECT_COMPANIES="1",
               TFAI_UPGRADE_RESTORE_POINT=BRANCH, TFAI_UPGRADE_WORKER_CONFIG=str(CONFIG), TFAI_UPGRADE_WORKER_BUILD=str(BUILD),
               TFAI_BACKUP_IDENTITY=str(key), TFAI_BACKUP_RECIPIENT=run("age-keygen", "-y", key).stdout.strip())
    for k in ("TFAI_PG_ADMIN_URL", "TFAI_BACKUP_DB_PASSWORD", "TFAI_UPGRADE_BACKUP", "TFAI_UPGRADE_FAULT"):
        env.pop(k, None)
    p = subprocess.Popen(["bash", "release/upgrade.sh"], cwd=U1, env=env, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                         stderr=subprocess.STDOUT, text=True)
    done = False
    with open(STATE / "upgrade.out", "w", encoding="utf-8") as log:
        for line in p.stdout:
            log.write(line)
            if line.startswith(("== ", "UPGRADE_", "E-")):
                print(clean(line.rstrip()), flush=True)
            if line.startswith("UPGRADE_WAITING_FOR_RESTORE_POINT"):
                try:
                    bad = make_branch((UPGRADE / "restore_point_before.json").stat().st_mtime)
                except (SystemExit, Exception) as x:  # noqa: BLE001 - whatever failed, the upgrade gets an empty name and stops
                    bad = str(x) or type(x).__name__
                if bad:
                    print("FAIL " + clean(bad), flush=True)
                p.stdin.write("\n" if bad else BRANCH + "\n")
                p.stdin.close()
            done = done or line.startswith(f"UPGRADE_OK schema_head={HEAD}")
    if p.wait() or not done:
        stop("the upgrade stopped. Change nothing and do not run it again: send this output. The first real step back is the plan's section 5")


def worker():
    cwd = U1 / "worker"
    out = run(sys.executable, "release/worker_config.py", "fill", "--config", CONFIG, "--binding", UPGRADE / "binding.json", cwd=U1)
    need("WORKER_CONFIG_OK" in out.stdout, "WORKER_CONFIG_OK with the new binding")
    out = run("npx", "--yes", "wrangler", "deploy", "--config", CONFIG.name, cwd=cwd)
    (STATE / "worker_deploy.log").write_text(out.stdout + out.stderr, encoding="utf-8")
    ok("Worker deployed")
    h = {}
    for _ in range(36):  # the version before it can still answer: only the new schema head counts
        h = healthz()
        if h.get("ok") is True and h.get("schema_head") == HEAD:
            break
        run("sleep", "5")
    print("healthz: " + clean(json.dumps(h)))
    need(h.get("ok") is True and h.get("schema_head") == HEAD and h.get("bindings_ok") is True and h.get("data_class") == "REAL",
         f"the Worker answers with schema head {HEAD}", "healthz is not as expected; change nothing and send this output")


def update():
    if night() and not E["TFAI_DB_NAME"].startswith("tfai_test_"):
        stop("between 01:30 and 04:00 Toronto time the nightly backup runs; nothing was changed")
    if not (STATE / "prod_branch.json").is_file() or not CONFIG.is_file():
        stop("run prepare first; nothing was changed")
    if (UPGRADE / "steps.log").exists():
        last = (UPGRADE / "steps.log").read_text(encoding="utf-8").strip().splitlines()[-1].split()
        if last[1:3] != ["FENCE_OFF", "OK"]:
            stop("an update was already started and did not end; change nothing and send this output")
        print("The database is already updated: only the Worker step runs.")
        if contract()["schema_head"] != HEAD:
            stop(f"the database is not at schema head {HEAD}; change nothing and send this output")
    else:
        prepare()
        print(f"\nThis updates PRODUCTION: database {OLD_HEAD} to {HEAD}, then the Worker {RELEASE[:7]}.")
        if input("Type UPDATE to start (anything else stops): ").strip() != "UPDATE":
            sys.exit("U1_STOPPED: production was not changed")
        upgrade()
    worker()
    print(f"U1_OK {datetime.datetime.now(datetime.timezone.utc):%Y-%m-%dT%H:%M:%SZ}")


# ------------------------------------------------------------------------------------------------------------- step 6
def text():
    import psycopg
    if contract()["schema_head"] != HEAD:
        stop(f"the database is not at schema head {HEAD}; nothing was changed")
    with psycopg.connect(host=E["TFAI_DB_HOST"], port=E["TFAI_DB_PORT"], dbname=E["TFAI_DB_NAME"], user="tfai_migrator",
                         password=E["TFAI_OPERATOR_DB_PASSWORD"], connect_timeout=20) as c:
        r = c.execute("SELECT id, kind, paths, google_account, cloud_project_ids, documents, lifecycle, reason, decided_by_id "
                      "FROM tfai_compliance_event ORDER BY id DESC LIMIT 1").fetchone()
        if not r or r[1] != "DECIDE" or r[2].get("AI_DRIVE_CONNECTOR") != "PERMITTED":
            stop("the last compliance record is not the decision that permits the Drive connector; nothing was changed")
        user = c.execute("SELECT username FROM auth_user WHERE id = %s", [r[8]]).fetchone()[0]
    if r[6]["on_disconnection"] == DISCONNECTION:
        print(f"Decision {r[0]} already has this text; nothing was changed\nU1_TEXT_OK")
        return
    note = (f"Owner decision: the text on disconnection is corrected, because AI_DRIVE_CONNECTOR is PERMITTED. Paths, account, projects, "
            f"documents and accounting retention are those of decision {r[0]}. Earlier note: {r[7]}")
    new = {"paths": r[2], "google_account": r[3], "cloud_project_ids": r[4], "documents": r[5],
           "lifecycle": dict(r[6], on_disconnection=DISCONNECTION), "note": note[:2000]}
    print(f"\nDecision {r[0]} stays as it is; only the text on disconnection changes.\n\nBEFORE: {r[6]['on_disconnection']}\n\nAFTER: {DISCONNECTION}\n")
    if input("Type PERMIT to record this decision (anything else stops): ").strip() != "PERMIT":
        sys.exit("U1_STOPPED: nothing was recorded")
    f = STATE / "decision_text.json"
    f.write_text(json.dumps(new, ensure_ascii=False, indent=1), encoding="utf-8")
    out = manage("tfai_compliance_decide", "--file", f, "--as", user).stdout
    print(clean(out.strip().splitlines()[0]) + "\nU1_TEXT_OK")


if __name__ == "__main__":
    STATE.mkdir(mode=0o700, exist_ok=True)
    if len(sys.argv) != 2 or sys.argv[1] not in ("prepare", "update", "text"):
        sys.exit("usage: update1.py prepare | update | text")
    backup_login()
    {"prepare": prepare, "update": update, "text": text}[sys.argv[1]]()
