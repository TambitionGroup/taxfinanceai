"""Check, and complete, the production Worker configuration of a release (REL-R1-REV-008; release/upgrade.md P-4).

The production configuration is the Owner's own copy of ``worker/wrangler.toml`` (for example
``worker/wrangler.production.toml``, ignored by Git): it holds the Worker name, ``PUBLIC_ORIGIN`` and the OAuth KV
namespace id, which never enter the repository. It lives in ``worker/`` because wrangler resolves ``main`` from the
configuration file's directory.

  check  --config FILE --data-class REAL|SYNTHETIC [--build DIR] [--binding FILE]
         Before the upgrade (``release/upgrade.sh`` PREFLIGHT): the file has every key of the release's
         ``worker/wrangler.toml`` and the same ``main`` and compatibility settings; ``PUBLIC_ORIGIN`` is an https
         origin, ``FORMER_ORIGIN`` empty or another one; ``SCHEMA_HEAD_MIN`` = ``SCHEMA_HEAD_MAX`` = the release's head; ``DATA_CLASS`` is the instance's; the
         ``[[kv_namespaces]]`` table (not ``[vars]``) binds ``OAUTH_KV`` to a namespace id. With ``--build``: the
         directory holds the bundle of ``wrangler deploy --dry-run --outdir DIR``, made after every file of
         ``worker/src``. With ``--binding`` (after the upgrade): ``INSTANCE_UID``, ``CONTRACT_DIGEST`` and
         ``DEPLOY_EPOCH`` equal ``manage.py tfai_contract``'s output (binding.json of the upgrade).
  fill   --config FILE --binding FILE
         After the upgrade: writes the three binding values into the file (nothing else changes), then checks it with
         the binding's data class.

Prints ``WORKER_CONFIG_OK`` or ``E-UPGRADE-WORKER-CONFIG: <reasons>`` (exit 1). The output holds key names and
reasons only, never the origin or the namespace id."""
import argparse
import json
import re
import sys
import tomllib
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
RELEASE_TOML = ROOT / "worker" / "wrangler.toml"
BINDING_VARS = {"INSTANCE_UID": "instance_uid", "CONTRACT_DIGEST": "contract_digest", "DEPLOY_EPOCH": "deploy_epoch"}


def _load(path):
    with open(path, "rb") as fh:
        return tomllib.load(fh)


def problems(cfg_path, data_class, build=None, binding=None):
    rel = _load(RELEASE_TOML)
    try:
        cfg = _load(cfg_path)
    except (OSError, tomllib.TOMLDecodeError) as e:
        return [f"the configuration cannot be read ({type(e).__name__})"]
    out = []
    if not isinstance(cfg.get("name"), str) or not re.fullmatch(r"[a-z0-9][a-z0-9-]{0,62}", cfg["name"]):
        out.append("name is missing or not a Worker name")
    for key in ("main", "compatibility_date", "compatibility_flags"):
        if cfg.get(key) != rel.get(key):
            out.append(f"{key} differs from the release's worker/wrangler.toml")
    if Path(cfg_path).resolve().parent != RELEASE_TOML.parent:
        out.append("the file is not in this release's worker/ directory (wrangler resolves main from there)")
    v, rv = cfg.get("vars", {}), rel.get("vars", {})
    if set(v) != set(rv):
        out.append(f"[vars] keys differ from the release's: missing {sorted(set(rv) - set(v))}, "
                   f"extra {sorted(set(v) - set(rv))}")
    if not re.fullmatch(r"https://[a-z0-9]([a-z0-9.-]{0,251}[a-z0-9])?", str(v.get("PUBLIC_ORIGIN", ""))):
        out.append("PUBLIC_ORIGIN is not an https origin (scheme and host only)")
    former = str(v.get("FORMER_ORIGIN", ""))
    if former and (former == v.get("PUBLIC_ORIGIN") or not re.fullmatch(r"https://[a-z0-9]([a-z0-9.-]{0,251}[a-z0-9])?", former)):
        out.append("FORMER_ORIGIN is neither empty nor another https origin (scheme and host only)")
    head = str(rv.get("SCHEMA_HEAD_MAX", ""))
    if not head or str(v.get("SCHEMA_HEAD_MIN")) != head or str(v.get("SCHEMA_HEAD_MAX")) != head:
        out.append(f"SCHEMA_HEAD_MIN and SCHEMA_HEAD_MAX must both be the release's head {head}")
    if v.get("DATA_CLASS") != data_class:
        out.append(f"DATA_CLASS is not the instance's data class {data_class}")
    if "OAUTH_KV" in v or "OAUTH_KV_ID" in v:
        out.append("the OAuth KV namespace belongs in [[kv_namespaces]], not in [vars]")
    kv = cfg.get("kv_namespaces", [])
    if not (isinstance(kv, list) and len(kv) == 1 and kv[0].get("binding") == "OAUTH_KV"
            and re.fullmatch(r"[0-9a-f]{32}", str(kv[0].get("id", "")))):
        out.append("[[kv_namespaces]] must bind OAUTH_KV to a namespace id (32 hexadecimal characters)")
    if build is not None:
        bundle = Path(build) / "index.js"
        if not bundle.is_file() or bundle.stat().st_size == 0:
            out.append("the dry-run build has no bundle (index.js); run wrangler deploy --dry-run --outdir")
        else:
            newest = max(p.stat().st_mtime for p in (ROOT / "worker" / "src").rglob("*") if p.is_file())
            if bundle.stat().st_mtime < newest:
                out.append("the dry-run bundle is older than worker/src; build it again from this checkout")
    if binding is not None:
        b = json.loads(Path(binding).read_text(encoding="utf-8").strip().splitlines()[-1])
        for var, key in BINDING_VARS.items():
            if str(v.get(var, "")) != str(b.get(key, "")):
                out.append(f"{var} is not the upgraded instance's (binding.json)")
        if str(b.get("schema_head")) != head:
            out.append(f"the instance's schema head {b.get('schema_head')} is not the release's {head}")
        if b.get("data_class") != data_class:
            out.append("the instance's data class differs")
    return out


def fill(cfg_path, binding):
    b = json.loads(Path(binding).read_text(encoding="utf-8").strip().splitlines()[-1])
    text = Path(cfg_path).read_text(encoding="utf-8")
    for var, key in BINDING_VARS.items():
        text, n = re.subn(rf'(?m)^({var}\s*=\s*)"[^"\n]*"', lambda m, val=str(b[key]): f'{m.group(1)}"{val}"', text)
        if n != 1:
            raise SystemExit(f"E-UPGRADE-WORKER-CONFIG: {var} occurs {n} times in the configuration; expected once")
    Path(cfg_path).write_text(text, encoding="utf-8")
    return b["data_class"]


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    sub = ap.add_subparsers(dest="cmd", required=True)
    c = sub.add_parser("check")
    c.add_argument("--config", required=True)
    c.add_argument("--data-class", required=True, choices=("REAL", "SYNTHETIC"))
    c.add_argument("--build")
    c.add_argument("--binding")
    f = sub.add_parser("fill")
    f.add_argument("--config", required=True)
    f.add_argument("--binding", required=True)
    a = ap.parse_args(argv)
    if a.cmd == "fill":
        found = problems(a.config, fill(a.config, a.binding), binding=a.binding)
    else:
        found = problems(a.config, a.data_class, build=a.build, binding=a.binding)
    if found:
        print("E-UPGRADE-WORKER-CONFIG: " + "; ".join(found), file=sys.stderr)
        return 1
    print("WORKER_CONFIG_OK")
    return 0


if __name__ == "__main__":
    sys.exit(main())
