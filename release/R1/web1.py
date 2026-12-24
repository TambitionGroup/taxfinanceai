"""The web assistant in production (Worker only; pull request #81): release/R1/TFAI_R1_Web1_Deployment_Plan.md
(TFAI-DEPLOY-R1-005). Run by the Owner, on the Owner's workstation, only after the Owner's authorization of the plan:

    python3 web1.py            checks and build, then, after the typed word UPDATE, the Worker
    python3 web1.py rollback   puts back the Worker version that served before, after the typed word ROLLBACK

The database is not touched and no password is needed. The output holds codes and states: no host, link or id."""
import datetime
import json
import re
import subprocess
import sys
import tomllib
from pathlib import Path

RELEASE, OLD = "79f541534eb81eb3f16faa0db147185c22839f0e", "506fdf016fa2a5e4bbfe6a3e44f4b8a03b61a8bd"  # RELEASE: the merge commit of pull request #81
HEAD = 48
CHANGED = {f"worker/src/{n}.js" for n in ("app", "ask", "home_view", "inbox_view", "kai_fonts", "lang", "look", "reset_view",
                                          "review_view", "settings_view", "web", "zh")}  # all that differs from OLD: web pages
PRODUCT = ("worker/src", "worker/package.json", "worker/package-lock.json", "worker/wrangler.toml", "agent", "*.sql", "*/migrations/*")
HOME = Path.home()
R0, U2, W1, STATE = HOME / "taxfinanceai", HOME / "tfai-r1u2", HOME / "tfai-r1w1", HOME / ".tfai-r1w1"
CONFIG = "wrangler.production.toml"
WRANGLER = ("npx", "--yes", "wrangler")
UUID = r"[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}"


def clean(text):
    text = re.sub(r"https?://\S+", "<url>", text)
    text = re.sub(r"\S+\.neon\.tech|\S+\.workers\.dev", "<host>", text)
    return re.sub(UUID + r"|\b[0-9a-f]{32}\b", "<id>", text)


def stop(text):
    sys.exit("W1_FAILED: " + clean(text))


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


def origin_of(cwd):
    return tomllib.loads((cwd / CONFIG).read_text(encoding="utf-8"))["vars"]["PUBLIC_ORIGIN"]


def new_page(cwd):
    """The sign-in page, open to everyone, carries the language buttons, which the version before does not have."""
    for _ in range(24):
        if 'action="/app/language' in run("curl", "-s", "--max-time", "20", origin_of(cwd) + "/app/", check=False).stdout:
            return True
        run("sleep", "5")
    return False


def healthy(cwd):
    origin = origin_of(cwd)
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
        stop("this update was already started; change nothing and send this output")
    run("git", "fetch", "-q", "origin", "main", cwd=R0)
    if not W1.exists():
        run("git", "worktree", "add", "-q", "--detach", W1, RELEASE, cwd=R0)
    need(run("git", "rev-parse", "HEAD", cwd=W1).stdout.strip() == RELEASE, f"checkout of the release {RELEASE[:7]}")
    need(run("git", "status", "--porcelain", "--untracked-files=no", cwd=W1).stdout == "", "the release checkout is unchanged")
    need(run("git", "rev-parse", "HEAD", cwd=U2).stdout.strip() == OLD, "the checkout of the running version is 506fdf0")
    diff = set(run("git", "diff", "--name-only", OLD, RELEASE, "--", *PRODUCT, cwd=W1).stdout.split())
    need(diff == CHANGED, "only the web pages differ from the running version")
    cwd = W1 / "worker"
    config = (U2 / "worker" / CONFIG).read_bytes()  # the configuration that serves now, with its binding
    (cwd / CONFIG).write_bytes(config)
    run("npm", "ci", "--ignore-scripts", cwd=cwd)
    build = STATE / "worker-build"
    run(*WRANGLER, "deploy", "--dry-run", "--config", CONFIG, "--outdir", build, cwd=cwd)
    out = run(sys.executable, "release/worker_config.py", "check", "--config", cwd / CONFIG, "--data-class", "REAL", "--build", build, cwd=W1)
    need("WORKER_CONFIG_OK" in out.stdout, "WORKER_CONFIG_OK")
    before = serving(cwd)
    need(healthy(cwd), "the running Worker is healthy, schema head 48; its version is noted for a rollback")
    print(f"\nThis updates the PRODUCTION Worker to {RELEASE[:7]}. The database is not touched.")
    if input("Type UPDATE to start (anything else stops): ").strip() != "UPDATE":
        sys.exit("W1_STOPPED: production was not changed")
    (STATE / "version_before").write_text(before, encoding="utf-8")
    out = run(*WRANGLER, "deploy", "--config", CONFIG, cwd=cwd)
    (STATE / "worker_deploy.log").write_text(out.stdout + out.stderr, encoding="utf-8")
    need(serving(cwd) != before, "the new Worker version serves all requests")
    need(healthy(cwd), "healthz: ok, schema head 48, bindings ok, REAL")
    need(new_page(cwd), "the sign-in page is the new one, with the language buttons")
    print(f"W1_OK {datetime.datetime.now(datetime.timezone.utc):%Y-%m-%dT%H:%M:%SZ}")


def rollback():
    cwd, f = W1 / "worker", STATE / "version_before"
    if not f.is_file():
        stop("no update was started; nothing was changed")
    before = f.read_text(encoding="utf-8").strip()
    if input("Type ROLLBACK to put back the Worker version before (anything else stops): ").strip() != "ROLLBACK":
        sys.exit("W1_STOPPED: production was not changed")
    run(*WRANGLER, "rollback", before, "--yes", "--message", "web assistant rolled back", "--config", CONFIG, cwd=cwd)
    need(serving(cwd) == before, "the Worker version before serves all requests")
    need(healthy(cwd), "healthz: ok, schema head 48, bindings ok, REAL")
    print("W1_ROLLED_BACK")


if __name__ == "__main__":
    STATE.mkdir(mode=0o700, exist_ok=True)
    if sys.argv[1:] not in ([], ["rollback"]):
        sys.exit("usage: web1.py [rollback]")
    rollback() if sys.argv[1:] else update()
