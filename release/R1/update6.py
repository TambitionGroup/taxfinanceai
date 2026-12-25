"""Production update 6 (schema head 61 to 62; pull requests #98 and #99): steps 1 to 6 of
release/R1/TFAI_R1_Update6_Deployment_Plan.md (TFAI-DEPLOY-R1-009). Run by the Owner, on the Owner's workstation, only after
the Owner's authorization of the plan and after update 5:

    prepare   steps 1 to 3: checkout, Worker configuration, build, read-only checks. Production is not changed. Repeatable
    update    steps 4 to 6: the Worker secret PUSH_KEY, then release/upgrade.sh with the retained branch made while it waits
              under the fence, then the Worker. Starts only after the typed word UPDATE, outside the hours of the nightly backup

It is update5.py with other values and the secret step of update4.py for the new key of the notifications. The key is made
here by Node.js, given to wrangler on its standard input and written to one file that only the Owner can read; it is never
printed. SIN_KEY is only looked for by its name. The functions of update1.py are used, which must lie beside this file. The
output holds counts, codes and states: no password, key, host, link, name or id."""
import datetime
import json
import os
import re
import subprocess
import sys
import tomllib

import update1 as u

RELEASE, OLD = "e3562a66b305925b9583f40f6afc72817d0fbf13", "d27d071f9350e15879eac9c5b4be27e9229569b8"  # RELEASE: main after pull request #98
HEAD, OLD_HEAD = 62, 61
E = os.environ
BASE, U6, STATE = u.HOME / "tfai-r1u5", u.HOME / "tfai-r1u6", u.HOME / ".tfai-r1u6"  # BASE: the checkout of the running database
UPGRADE, CONFIG, BUILD = STATE / "upgrade", U6 / "worker" / "wrangler.production.toml", STATE / "worker-build"
BRANCH = "pre-r1-update-6"
OLD_SECRET = "SIN_KEY"  # made by update 4
SECRET, KEY_FILE = "PUSH_KEY", STATE / "PUSH_KEY"  # docs/runbook/TFAI_Runbook.md, section 3
MAKE_KEY = ("process.stdout.write(JSON.stringify(require('crypto').generateKeyPairSync('ec', {namedCurve: 'P-256'})"
            ".privateKey.export({format: 'jwk'})))")
ROWS = ("companies", "setup_rows", "business_rows")


def stop(text):
    sys.exit("U6_FAILED: " + u.clean(text))


# the functions of update1.py read these names when they run
u.RELEASE, u.OLD, u.HEAD, u.OLD_HEAD, u.BRANCH, u.stop = RELEASE, OLD, HEAD, OLD_HEAD, BRANCH, stop
u.U1, u.STATE, u.UPGRADE, u.CONFIG, u.BUILD = U6, STATE, UPGRADE, CONFIG, BUILD
need, run, manage = u.need, u.run, u.manage


def inventory():
    return json.loads(manage("tfai_upgrade_migrate", "--inventory").stdout.strip().splitlines()[-1])


def note_version():
    out = run("npx", "--yes", "wrangler", "deployments", "status", "--json", "--config", CONFIG.name, cwd=U6 / "worker").stdout
    serving = json.loads(out)["versions"]
    need(len(serving) == 1 and serving[0]["percentage"] == 100, "one Worker version serves all requests; it is noted for a rollback")
    (STATE / "version_before").write_text(serving[0]["version_id"], encoding="utf-8")


def secret_set(name=SECRET):
    out = run("npx", "--yes", "wrangler", "secret", "list", "--format", "json", "--config", CONFIG.name, cwd=U6 / "worker").stdout
    return name in {x["name"] for x in json.loads(out)}


def is_key(text):
    """One P-256 private key as a JSON Web Key, as worker/src/push.js reads it."""
    try:
        k = json.loads(text)
        return (k["kty"], k["crv"]) == ("EC", "P-256") and all(re.fullmatch(r"[A-Za-z0-9_-]{43}", k[n]) for n in "xyd")
    except (ValueError, KeyError, TypeError):
        return False


def secret():
    """The key that signs the notifications. A key that is set already is never replaced: the devices are bound to it."""
    if secret_set():
        u.ok(SECRET + " is set already and was not changed")
        return
    if not KEY_FILE.exists():
        made = run("node", "-e", MAKE_KEY).stdout
        with os.fdopen(os.open(KEY_FILE, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600), "w") as f:
            f.write(made + "\n")
    key = KEY_FILE.read_text().strip()
    need(is_key(key), "the new key of the notifications has the right form")
    p = subprocess.run(["npx", "--yes", "wrangler", "secret", "put", SECRET, "--config", CONFIG.name], cwd=U6 / "worker",
                       input=key + "\n", capture_output=True, text=True)
    if p.returncode or not secret_set():
        said = (p.stderr or p.stdout).replace(key, "***").replace(json.loads(key)["d"], "***").strip()[-600:]
        stop(f"{SECRET} could not be set (exit {p.returncode}): {said}\nThe database and the Worker's code were not changed")
    u.ok(f"{SECRET} is set. Its copy is the file {KEY_FILE.name} in {STATE.name}")
    for _ in range(12):  # the secret makes a new version of the same Worker
        h = u.healthz()
        if h.get("ok") is True and h.get("schema_head") == OLD_HEAD:
            break
        run("sleep", "5")
    need(h.get("ok") is True and h.get("schema_head") == OLD_HEAD, f"the Worker still answers with schema head {OLD_HEAD}")
    note_version()  # a rollback to the version before the secret would ask a question


def prepare():
    if (UPGRADE / "steps.log").exists():
        stop("an update was already started (its directory exists); nothing was changed")
    run("git", "fetch", "-q", "origin", "main", cwd=u.R0)
    if not U6.exists():
        run("git", "worktree", "add", "-q", "--detach", U6, RELEASE, cwd=u.R0)
    need(run("git", "rev-parse", "HEAD", cwd=U6).stdout.strip() == RELEASE, f"checkout of the release {RELEASE[:7]}")
    need(run("git", "status", "--porcelain", "--untracked-files=no", cwd=U6).stdout == "", "the release checkout is unchanged")
    need(run("git", "rev-parse", "HEAD", cwd=BASE).stdout.strip() == OLD, f"the checkout for a rollback is {OLD[:7]}")

    text = (BASE / "worker" / "wrangler.production.toml").read_text(encoding="utf-8")
    old, release = tomllib.loads(text), tomllib.loads((U6 / "worker" / "wrangler.toml").read_text(encoding="utf-8"))
    need(set(old["vars"]) == set(release["vars"]) and set(old) == set(release) and old["triggers"] == release["triggers"],
         "the Worker configuration has the same keys and the same daily run as before")
    for k in ("SCHEMA_HEAD_MIN", "SCHEMA_HEAD_MAX"):
        text, n = re.subn(rf'(?m)^{k} = "{OLD_HEAD}"', f'{k} = "{HEAD}"', text)
        need(n == 1, f"{k} = {HEAD}")
    CONFIG.write_text(text, encoding="utf-8")
    run("npm", "ci", "--ignore-scripts", cwd=U6 / "worker")
    run("npx", "--yes", "wrangler", "deploy", "--dry-run", "--config", CONFIG.name, "--outdir", BUILD, cwd=U6 / "worker")
    out = run(sys.executable, "release/worker_config.py", "check", "--config", CONFIG, "--data-class", "REAL", "--build", BUILD, cwd=U6)
    need("WORKER_CONFIG_OK" in out.stdout, "WORKER_CONFIG_OK")
    note_version()
    need(secret_set(OLD_SECRET), OLD_SECRET + " is set in the Worker; the update leaves it as it is")
    print("     " + SECRET + (" is set already; the update leaves it as it is" if secret_set() else " is not set yet; the update makes it"))

    c = u.contract()
    need((c["schema_head"], c["data_class"], c["mode"]) == (OLD_HEAD, "REAL", "NORMAL"),
         f"database: schema_head {c['schema_head']}, data_class {c['data_class']}, mode {c['mode']}")
    (STATE / "contract_before.json").write_text(json.dumps(c), encoding="utf-8")
    need('"OK"' in manage("tfai_upgrade_migrate", "--users").stdout, "one active account")
    inv = inventory()
    need(inv["result"] == "OK", f"inventory: {inv['companies']} companies, {inv['business_rows_total']} business rows")
    h = u.healthz()
    need(h.get("ok") is True and h.get("schema_head") == OLD_HEAD, f"the Worker answers with schema head {OLD_HEAD}")

    owner = run("npx", "--yes", "neonctl", "connection-string", "--project-id", (u.OLD_STATE / "neon_project").read_text().strip(),
                "--database-name", E["TFAI_DB_NAME"], "--role-name", "neondb_owner").stdout
    ep = re.search(r"@([^./:]+)", owner)
    need(ep and ep[1].removesuffix("-pooler") == E["TFAI_DB_HOST"].split(".")[0].removesuffix("-pooler"),
         "the Neon project is the one of the production database")
    b = u.branches()
    prod = [x for x in b if x.get("default")]
    need(len(prod) == 1, f"one production branch, {len(b)} branches in the project")
    need(not any(x["name"] == BRANCH for x in b), f"no branch {BRANCH} exists yet")
    need(len(b) <= u.BRANCH_LIMIT - 2, "two free branch places: the retained branch and the one a rollback preserves")
    (STATE / "prod_branch.json").write_text(json.dumps({"id": prod[0]["id"]}), encoding="utf-8")
    for tool in ("age", "age-keygen", "git", "curl", "node"):
        run("sh", "-c", f"command -v {tool}")
    need((u.OLD_STATE / "age.key").is_file(), "the age key of the first deployment is present")
    print("U6_READY: production was not changed")


def upgrade():
    key = u.OLD_STATE / "age.key"
    env = dict(E, TFAI_PYTHON=sys.executable, TFAI_UPGRADE_DIR=str(UPGRADE), TFAI_UPGRADE_RESTORE_POINT=BRANCH,
               TFAI_UPGRADE_WORKER_CONFIG=str(CONFIG), TFAI_UPGRADE_WORKER_BUILD=str(BUILD), TFAI_BACKUP_IDENTITY=str(key),
               TFAI_BACKUP_RECIPIENT=run("age-keygen", "-y", key).stdout.strip())
    for k in ("TFAI_PG_ADMIN_URL", "TFAI_BACKUP_DB_PASSWORD", "TFAI_UPGRADE_BACKUP", "TFAI_UPGRADE_FAULT", "TFAI_UPGRADE_EXPECT_COMPANIES"):
        env.pop(k, None)
    p = subprocess.Popen(["bash", "release/upgrade.sh"], cwd=U6, env=env, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                         stderr=subprocess.STDOUT, text=True)
    done = False
    with open(STATE / "upgrade.out", "w", encoding="utf-8") as log:
        for line in p.stdout:
            log.write(line)
            if line.startswith(("== ", "UPGRADE_", "E-")):
                print(u.clean(line.rstrip()), flush=True)
            if line.startswith("UPGRADE_WAITING_FOR_RESTORE_POINT"):
                try:
                    bad = u.make_branch((UPGRADE / "restore_point_before.json").stat().st_mtime)
                except (SystemExit, Exception) as x:  # noqa: BLE001 - whatever failed, the upgrade gets an empty name and stops
                    bad = str(x) or type(x).__name__
                if bad:
                    print("FAIL " + u.clean(bad), flush=True)
                p.stdin.write("\n" if bad else BRANCH + "\n")
                p.stdin.close()
            done = done or line.startswith(f"UPGRADE_OK schema_head={HEAD}")
    if p.wait() or not done:
        stop("the upgrade stopped. Change nothing and do not run it again: send this output. The first real step back is the plan's section 5")


def same_rows():
    """Every count taken under the fence is the same now. The old Worker refuses schema head 62, so nothing wrote meanwhile."""
    before, now = json.loads((UPGRADE / "inventory.json").read_text(encoding="utf-8").strip().splitlines()[-1]), inventory()
    moved = sorted(t for k in ROWS[1:] for t in set(before[k]) | set(now[k]) if before[k].get(t, 0) != now[k].get(t, 0))
    need(before["companies"] == now["companies"] and not moved,
         f"the records are kept: {now['companies']} companies, {now['business_rows_total']} business rows, as before the migration",
         "a count differs from the one before the migration (" + ", ".join(moved or ["companies"]) + "); change nothing and send this output")
    (STATE / "rows_kept").touch()


def update():
    if u.night() and not E["TFAI_DB_NAME"].startswith("tfai_test_"):
        stop("between 01:30 and 04:00 Toronto time the nightly backup runs; nothing was changed")
    if not (STATE / "prod_branch.json").is_file() or not CONFIG.is_file():
        stop("run prepare first; nothing was changed")
    if (UPGRADE / "steps.log").exists():
        last = (UPGRADE / "steps.log").read_text(encoding="utf-8").strip().splitlines()[-1].split()
        if last[1:3] != ["FENCE_OFF", "OK"]:
            stop("an update was already started and did not end; change nothing and send this output")
        print("The database is already updated: only the Worker step runs.")
        if u.contract()["schema_head"] != HEAD:
            stop(f"the database is not at schema head {HEAD}; change nothing and send this output")
    else:
        prepare()
        print(f"\nThis updates PRODUCTION: database {OLD_HEAD} to {HEAD}, then the Worker {RELEASE[:7]}.")
        if input("Type UPDATE to start (anything else stops): ").strip() != "UPDATE":
            sys.exit("U6_STOPPED: production was not changed")
        secret()
        upgrade()
    if not (STATE / "rows_kept").exists():
        same_rows()
    u.worker()
    log = (STATE / "worker_deploy.log").read_text(encoding="utf-8")
    crons = tomllib.loads(CONFIG.read_text(encoding="utf-8"))["triggers"]["crons"]
    need(all("schedule: " + c in log for c in crons), "the daily run of the calendar is set",
         "the daily run of the calendar is not confirmed; everything else is updated. Change nothing and send this output")
    print(f"U6_OK {datetime.datetime.now(datetime.timezone.utc):%Y-%m-%dT%H:%M:%SZ}")


if __name__ == "__main__":
    STATE.mkdir(mode=0o700, exist_ok=True)
    if len(sys.argv) != 2 or sys.argv[1] not in ("prepare", "update"):
        sys.exit("usage: update6.py prepare | update")
    u.backup_login()
    {"prepare": prepare, "update": update}[sys.argv[1]]()
