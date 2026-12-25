"""Production correction UL-023 (Worker only; pull request #77): the steps of release/R1/TFAI_R1_Fix1_Deployment_Plan.md
(TFAI-DEPLOY-R1-003). Run by the Owner, on the Owner's workstation, only after the Owner's authorization of the plan:

    python3 fix1.py            checks and build, then, after the typed word UPDATE, the Worker
    python3 fix1.py rollback   puts back the Worker version that served before, after the typed word ROLLBACK

The database is not touched and no password is needed. The output holds codes and states: no host, link or id."""
import datetime
import json
import re
import subprocess
import sys
import tomllib
from pathlib import Path

RELEASE, OLD = "63f58e1369c0e6a79c4838d099172f233c876752", "cf7cb6597869fce9fc0e6dfa4d4b0a0aa94acce5"  # RELEASE: the merge commit of pull request #77
HEAD = 44
CHANGED = {"worker/src/tools.js"}  # the only file of the running product that differs from OLD
PRODUCT = ("worker/src", "worker/package.json", "worker/package-lock.json", "worker/wrangler.toml", "agent", "*.sql", "*/migrations/*")
HOME = Path.home()
R0, U1, F1, STATE = HOME / "taxfinanceai", HOME / "tfai-r1u1", HOME / "tfai-r1f1", HOME / ".tfai-r1f1"
CONFIG = "wrangler.production.toml"
WRANGLER = ("npx", "--yes", "wrangler")
UUID = r"[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}"


def clean(text):
    text = re.sub(r"https?://\S+", "<url>", text)
    text = re.sub(r"\S+\.neon\.tech|\S+\.workers\.dev", "<host>", text)
    return re.sub(UUID + r"|\b[0-9a-f]{32}\b", "<id>", text)


def stop(text):
    sys.exit("F1_FAILED: " + clean(text))


def need(cond, text):
    print("OK   " + clean(text), flush=True) if cond else stop(text)


def run(*cmd, cwd=None, check=True):
    r = subprocess.run([str(c) for c in cmd], cwd=cwd, stdin=subprocess.DEVNULL, capture_output=True, text=True)
    if check and r.returncode:
        tail = "\n".join((r.stderr.strip() or r.stdout.strip()).splitlines()[-6:])
        stop(f"{cmd[0]} {cmd[1] if len(cmd) > 1 else ''} ended with exit {r.returncode}: {tail[-900:]}")
    return r


def serving(cwd):
    """The Worker version that serves all requests now."""
    d = json.loads(run(*WRANGLER, "deployments", "status", "--json", "--config", CONFIG, cwd=cwd).stdout)
    v = d["versions"]
    if len(v) != 1 or v[0]["percentage"] != 100:
        stop("more than one Worker version serves requests")
    return v[0]["version_id"]


def healthy(cwd):
    origin = tomllib.loads((cwd / CONFIG).read_text(encoding="utf-8"))["vars"]["PUBLIC_ORIGIN"]
    for _ in range(24):
        r = run("curl", "-s", "--max-time", "20", origin + "/healthz", check=False)
        try:
            h = json.loads(r.stdout)
        except ValueError:
            h = {}
        if h.get("ok") is True and h.get("schema_head") == HEAD and h.get("bindings_ok") is True and h.get("data_class") == "REAL":
            return True
        run("sleep", "5")
    return False


def update():
    if (STATE / "version_before").exists():
        stop("this correction was already started; change nothing and send this output")
    run("git", "fetch", "-q", "origin", "main", cwd=R0)
    if not F1.exists():
        run("git", "worktree", "add", "-q", "--detach", F1, RELEASE, cwd=R0)
    need(run("git", "rev-parse", "HEAD", cwd=F1).stdout.strip() == RELEASE, f"checkout of the release {RELEASE[:7]}")
    need(run("git", "status", "--porcelain", "--untracked-files=no", cwd=F1).stdout == "", "the release checkout is unchanged")
    need(run("git", "rev-parse", "HEAD", cwd=U1).stdout.strip() == OLD, "the checkout of the running version is cf7cb65")
    diff = set(run("git", "diff", "--name-only", OLD, RELEASE, "--", *PRODUCT, cwd=F1).stdout.split())
    need(diff == CHANGED, "only worker/src/tools.js differs from the running version")
    cwd = F1 / "worker"
    config = (U1 / "worker" / CONFIG).read_bytes()  # the configuration that serves now, with its binding
    (cwd / CONFIG).write_bytes(config)
    run("npm", "ci", "--ignore-scripts", cwd=cwd)
    build = STATE / "worker-build"
    run(*WRANGLER, "deploy", "--dry-run", "--config", CONFIG, "--outdir", build, cwd=cwd)
    out = run(sys.executable, "release/worker_config.py", "check", "--config", cwd / CONFIG, "--data-class", "REAL", "--build", build, cwd=F1)
    need("WORKER_CONFIG_OK" in out.stdout, "WORKER_CONFIG_OK")
    before = serving(cwd)
    need(healthy(cwd), "the running Worker is healthy, schema head 44; its version is noted for a rollback")
    print(f"\nThis updates the PRODUCTION Worker to {RELEASE[:7]}. The database is not touched.")
    if input("Type UPDATE to start (anything else stops): ").strip() != "UPDATE":
        sys.exit("F1_STOPPED: production was not changed")
    (STATE / "version_before").write_text(before, encoding="utf-8")
    out = run(*WRANGLER, "deploy", "--config", CONFIG, cwd=cwd)
    (STATE / "worker_deploy.log").write_text(out.stdout + out.stderr, encoding="utf-8")
    need(serving(cwd) != before, "the new Worker version serves all requests")
    need(healthy(cwd), "healthz: ok, schema head 44, bindings ok, REAL")
    print(f"F1_OK {datetime.datetime.now(datetime.timezone.utc):%Y-%m-%dT%H:%M:%SZ}")


def rollback():
    cwd, f = F1 / "worker", STATE / "version_before"
    if not f.is_file():
        stop("no correction was started; nothing was changed")
    before = f.read_text(encoding="utf-8").strip()
    if input("Type ROLLBACK to put back the Worker version before (anything else stops): ").strip() != "ROLLBACK":
        sys.exit("F1_STOPPED: production was not changed")
    run(*WRANGLER, "rollback", before, "--yes", "--message", "UL-023 rolled back", "--config", CONFIG, cwd=cwd)
    need(serving(cwd) == before, "the Worker version before serves all requests")
    need(healthy(cwd), "healthz: ok, schema head 44, bindings ok, REAL")
    print("F1_ROLLED_BACK")


if __name__ == "__main__":
    STATE.mkdir(mode=0o700, exist_ok=True)
    if sys.argv[1:] not in ([], ["rollback"]):
        sys.exit("usage: fix1.py [rollback]")
    rollback() if sys.argv[1:] else update()
