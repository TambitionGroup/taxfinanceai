"""Production update 7 (go-live 1 of the next version, schema head 62 to 78; pull requests #102 to #106): part A of
release/R1/TFAI_R1_Update7_Deployment_Plan.md (TFAI-DEPLOY-R1-010). Run by the Owner, on the Owner's workstation, only after
the Owner's authorization of the plan and after the merges:

    prepare             checkout, Worker configuration, build, read-only checks. Production is not changed. Repeatable
    update              release/upgrade.sh, then the Worker, then the kind of the installation (PLATFORM). Starts only after
                        the typed word UPDATE, outside the hours of the nightly backup
    update-with-branch  the same, with a retained Neon branch made while release/upgrade.sh waits under the fence

No archive is made for the release (Owner, TFAI-DEC-NEXT-005): the nightly backup must be complete and recent. The moment to
which Neon can take the database back is written down in both ways. It is update6.py with other values, without the step that
made a secret: SIN_KEY and PUSH_KEY are only looked for by their names. The functions of update1.py are used, which must lie
beside this file. The output holds counts, codes, times and states: no password, key, host, link, name or id."""
import datetime
import hashlib
import json
import os
import re
import subprocess
import sys
import tomllib

import update1 as u

RELEASE, OLD = "1fd29df278de24429a3651bfb9c83eedc8408561", "e3562a66b305925b9583f40f6afc72817d0fbf13"  # RELEASE: the release candidate itself
HEAD, OLD_HEAD = 78, 62
E = os.environ
BASE, U7, STATE = u.HOME / "tfai-r1u6", u.HOME / "tfai-r1u7", u.HOME / ".tfai-r1u7"  # BASE: the checkout of the running database
UPGRADE, CONFIG, BUILD = STATE / "upgrade", U7 / "worker" / "wrangler.production.toml", STATE / "worker-build"
BRANCH = "pre-r1-update-7"
SECRETS = ("SIN_KEY", "PUSH_KEY")  # made by updates 4 and 6
ROWS = ("companies", "setup_rows", "business_rows")
GROWS = "tfai_invoice_mark"  # banking 0054 writes down who accepted an invoice before this version


def stop(text):
    sys.exit("U7_FAILED: " + u.clean(text))


# the functions of update1.py read these names when they run
u.RELEASE, u.OLD, u.HEAD, u.OLD_HEAD, u.BRANCH, u.stop = RELEASE, OLD, HEAD, OLD_HEAD, BRANCH, stop
u.U1, u.STATE, u.UPGRADE, u.CONFIG, u.BUILD = U7, STATE, UPGRADE, CONFIG, BUILD
need, run, manage = u.need, u.run, u.manage


def last_json(text):
    return json.loads([x for x in text.splitlines() if x.startswith("{")][-1])


def inventory():
    return last_json(manage("tfai_upgrade_migrate", "--inventory").stdout)


def nightly():
    """The check of release/upgrade.sh (P-9), made here too: a refusal there would leave a started update behind."""
    status, at = last_json(manage("tfai_bk", "status").stdout), datetime.datetime.fromisoformat
    sets = [s for s in status["sets"] if s["state"] in ("COMPLETE", "RELEASED") and s.get("pruned_at") is None]
    need(sets, "a complete nightly backup exists", "there is no complete nightly backup; nothing was changed")
    last = max(sets, key=lambda s: at(s["completed_at"]))
    held = max([at(last["completed_at"])] + [at(r["at"]) for r in status["runs"]
                                             if r["outcome"] == "SKIPPED_UNCHANGED" and r["set_id"] == last["set_id"]])
    hours = (datetime.datetime.now(datetime.timezone.utc) - held).total_seconds() / 3600
    need(hours < 47, f"the newest nightly backup is complete, made {last['created_at'][:16]} UTC and confirmed {hours:.0f} hours ago",
         f"the newest complete nightly backup was confirmed {hours:.0f} hours ago; 48 are allowed. Nothing was changed")


def worker_configuration():
    text = (BASE / "worker" / "wrangler.production.toml").read_text(encoding="utf-8")
    old, release = tomllib.loads(text), tomllib.loads((U7 / "worker" / "wrangler.toml").read_text(encoding="utf-8"))
    need(set(old["vars"]) == set(release["vars"]) and set(old) == set(release), "the Worker configuration has the same keys as before")
    for k in ("SCHEMA_HEAD_MIN", "SCHEMA_HEAD_MAX"):
        text, n = re.subn(rf'(?m)^{k} = "{OLD_HEAD}"', f'{k} = "{HEAD}"', text)
        need(n == 1, f"{k} = {HEAD}")
    text, n = re.subn(r"(?m)^crons = \[.*\]$", "crons = " + json.dumps(release["triggers"]["crons"]), text)
    need(n == 1 and tomllib.loads(text)["triggers"] == release["triggers"],
         "the runs of the Worker are those of the release: " + ", ".join(release["triggers"]["crons"]) + " (UTC)")
    CONFIG.write_text(text, encoding="utf-8")


def prepare(places=1):
    if (UPGRADE / "steps.log").exists():
        stop("an update was already started (its directory exists); nothing was changed")
    run("git", "fetch", "-q", "origin", "main", cwd=u.R0)
    need(run("git", "merge-base", "--is-ancestor", RELEASE, "origin/main", cwd=u.R0, check=False).returncode == 0,
         f"the release {RELEASE[:7]} is merged into main", f"the release {RELEASE[:7]} is not in main yet; nothing was changed")
    if not U7.exists():
        run("git", "worktree", "add", "-q", "--detach", U7, RELEASE, cwd=u.R0)
    need(run("git", "rev-parse", "HEAD", cwd=U7).stdout.strip() == RELEASE, f"checkout of the release {RELEASE[:7]}")
    need(run("git", "status", "--porcelain", "--untracked-files=no", cwd=U7).stdout == "", "the release checkout is unchanged")
    need(run("git", "rev-parse", "HEAD", cwd=BASE).stdout.strip() == OLD, f"the checkout for a rollback is {OLD[:7]}")

    worker_configuration()
    run("npm", "ci", "--ignore-scripts", cwd=U7 / "worker")
    run("npx", "--yes", "wrangler", "deploy", "--dry-run", "--config", CONFIG.name, "--outdir", BUILD, cwd=U7 / "worker")
    out = run(sys.executable, "release/worker_config.py", "check", "--config", CONFIG, "--data-class", "REAL", "--build", BUILD, cwd=U7)
    need("WORKER_CONFIG_OK" in out.stdout, "WORKER_CONFIG_OK")
    out = run("npx", "--yes", "wrangler", "deployments", "status", "--json", "--config", CONFIG.name, cwd=U7 / "worker").stdout
    serving = json.loads(out)["versions"]
    need(len(serving) == 1 and serving[0]["percentage"] == 100, "one Worker version serves all requests; it is noted for a rollback")
    (STATE / "version_before").write_text(serving[0]["version_id"], encoding="utf-8")
    out = run("npx", "--yes", "wrangler", "secret", "list", "--format", "json", "--config", CONFIG.name, cwd=U7 / "worker").stdout
    there = {x["name"] for x in json.loads(out)}
    for name in SECRETS:
        need(name in there, name + " is set in the Worker; the update leaves it as it is", name + " is not set in the Worker")

    c = u.contract()
    need((c["schema_head"], c["data_class"], c["mode"]) == (OLD_HEAD, "REAL", "NORMAL"),
         f"database: schema_head {c['schema_head']}, data_class {c['data_class']}, mode {c['mode']}")
    (STATE / "contract_before.json").write_text(json.dumps(c), encoding="utf-8")
    need('"OK"' in manage("tfai_upgrade_migrate", "--users").stdout, "one active account")
    inv = inventory()
    need(inv["result"] == "OK", f"inventory: {inv['companies']} companies, {inv['business_rows_total']} business rows")
    nightly()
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
    free = u.BRANCH_LIMIT - len(b)
    need(free >= places, f"{free} free branch places; a rollback needs one, the retained branch another",
         f"{free} free branch places, {places} needed; nothing was changed")
    (STATE / "prod_branch.json").write_text(json.dumps({"id": prod[0]["id"]}), encoding="utf-8")
    for tool in ("age-keygen", "git", "curl"):
        run("sh", "-c", f"command -v {tool}")
    need((u.OLD_STATE / "age.key").is_file(), "the age key of the first deployment is present")
    print("U7_READY: production was not changed")


def way_back():
    """The moment to which Neon can take the database back: under the fence and one second before the migration was recorded."""
    import psycopg
    with psycopg.connect(E["TFAI_BACKUP_DB_URL"], connect_timeout=20) as c:
        fence, moment = c.execute(
            "SELECT max(at) FILTER (WHERE action = 'MAINTENANCE_ON'), max(at) FILTER (WHERE action = 'UPGRADE_MIGRATED' AND "
            "(detail ->> 'schema_head_after')::int = %s) - interval '1 second' FROM tfai_audit_event WHERE company_id IS NULL",
            [HEAD]).fetchone()
    if moment is None or fence is None or fence >= moment:
        print("     the moment before the migration could not be read from the database")
        return
    text = moment.astimezone(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%S.%f")[:-3] + "Z"
    (STATE / "restore_to").write_text(text + "\n", encoding="utf-8")
    u.ok(f"way back: the database before the migration is that of {text} (plan, section 5)")


def upgrade(branch):
    key = u.OLD_STATE / "age.key"
    env = dict(E, TFAI_PYTHON=sys.executable, TFAI_UPGRADE_DIR=str(UPGRADE), TFAI_UPGRADE_BACKUP="NIGHTLY",
               TFAI_UPGRADE_RESTORE_POINT=BRANCH if branch else "none", TFAI_UPGRADE_WORKER_CONFIG=str(CONFIG),
               TFAI_UPGRADE_WORKER_BUILD=str(BUILD), TFAI_BACKUP_IDENTITY=str(key),
               TFAI_BACKUP_RECIPIENT=run("age-keygen", "-y", key).stdout.strip())
    for k in ("TFAI_PG_ADMIN_URL", "TFAI_BACKUP_DB_PASSWORD", "TFAI_UPGRADE_FAULT", "TFAI_UPGRADE_EXPECT_COMPANIES"):
        env.pop(k, None)
    p = subprocess.Popen(["bash", "release/upgrade.sh"], cwd=U7, env=env, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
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
    failed = p.wait() or not done
    try:
        way_back()  # also after a failure: the migration may have been committed before it
    except Exception as x:  # noqa: BLE001 - the plan names the second source of the moment, steps.log
        print("     the moment before the migration could not be read: " + type(x).__name__)
    if failed:
        stop("the upgrade stopped. Change nothing and do not run it again: send this output. The first real step back is the plan's section 5")


def same_rows():
    """Every count taken under the fence is the same now, but for the accepted invoices that the migration writes down. The old
    Worker refuses schema head 78, so nothing else wrote meanwhile."""
    before, now = last_json((UPGRADE / "inventory.json").read_text(encoding="utf-8")), inventory()
    moved = sorted(t for k in ROWS[1:] for t in set(before[k]) | set(now[k]) if t != GROWS and before[k].get(t, 0) != now[k].get(t, 0))
    more = now["business_rows"].get(GROWS, 0) - before["business_rows"].get(GROWS, 0)
    if more < 0:
        moved.append(GROWS)
    need(before["companies"] == now["companies"] and not moved,
         f"the records are kept: {now['companies']} companies, {before['business_rows_total']} business rows as before the migration, "
         f"and {more} new marks for invoices that were accepted before it",
         "a count differs from the one before the migration (" + ", ".join(moved or ["companies"]) + "); change nothing and send this output")
    (STATE / "rows_kept").touch()


def edition():
    """The Owner's own installation is the platform (OD-167). Without a value it would count as an owner edition."""
    out = last_json(manage("tfai_installation", "--show").stdout)
    if not out["edition_set"]:
        out = last_json(manage("tfai_installation", "--edition", "PLATFORM", "--by", "Owner").stdout)
    need(out["edition"] == "PLATFORM" and out["administrator"],
         f"the installation is the platform, with one administrator; own companies: {out['companies']['own']}",
         "the kind of the installation or its administrator is not as expected; everything else is updated. Change nothing and send this output")


def update(branch):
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
        prepare(places=2 if branch else 1)
        print(f"\nThis updates PRODUCTION: database {OLD_HEAD} to {HEAD}, then the Worker {RELEASE[:7]}. No archive is made; "
              + (f"the branch {BRANCH} is made first." if branch else "no branch is made: the way back is the history that Neon keeps."))
        if input("Type UPDATE to start (anything else stops): ").strip() != "UPDATE":
            sys.exit("U7_STOPPED: production was not changed")
        upgrade(branch)
    if not (STATE / "rows_kept").exists():
        same_rows()
    u.worker()
    edition()
    log = (STATE / "worker_deploy.log").read_text(encoding="utf-8")
    crons = tomllib.loads(CONFIG.read_text(encoding="utf-8"))["triggers"]["crons"]
    need(all("schedule: " + c in log for c in crons), "the runs of the Worker are set (exchange rates, calendar)",
         "the runs of the Worker are not confirmed; everything else is updated. Change nothing and send this output")
    print("For Google Apps Script, TFAI_IN_RELEASE_DIGEST: " + hashlib.sha256((U7 / "agent/k4/intake.js").read_bytes()).hexdigest())
    print(f"U7_OK {datetime.datetime.now(datetime.timezone.utc):%Y-%m-%dT%H:%M:%SZ}")


if __name__ == "__main__":
    STATE.mkdir(mode=0o700, exist_ok=True)
    stages = {"prepare": prepare, "update": lambda: update(False), "update-with-branch": lambda: update(True)}
    if len(sys.argv) != 2 or sys.argv[1] not in stages:
        sys.exit("usage: update7.py prepare | update | update-with-branch")
    u.backup_login()
    stages[sys.argv[1]]()
