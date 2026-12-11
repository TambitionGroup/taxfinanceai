"""REV-023 advice H2J-N01: the machine-readable lock-order inventory (docs/design/TFAI_Lock_Order.json) lists every
advisory-lock key of the product code, and every listed acquisition path follows the one global order."""
import json
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
INVENTORY = json.loads((ROOT / "docs" / "design" / "TFAI_Lock_Order.json").read_text(encoding="utf-8"))
LOCK_CALL = re.compile(r"pg_advisory_xact_lock(?:_shared)?\(\s*(?:public\.)?"
                       r"(?:(tfai_[a-z_]+_lock_key)\(|hashtextextended\('([a-z-]+:?)')")


def product_files():
    for path in ROOT.rglob("*"):
        rel = path.relative_to(ROOT).as_posix()
        if path.suffix in (".sql", ".py") and not rel.startswith(("tests/", "docs/", ".venv/", "evidence/", "worker/")) \
                and "/node_modules/" not in rel:
            yield rel, path.read_text(encoding="utf-8", errors="replace")


def test_the_order_names_every_lock_once_and_every_path_follows_it():
    order = INVENTORY["order"]
    assert len(order) == len(set(order)) and set(order) == set(INVENTORY["locks"])
    for name, locks in INVENTORY["paths"].items():
        idx = [order.index(lk) for lk in locks]
        assert idx == sorted(idx) and len(idx) == len(set(idx)), f"{name}: {locks} is not in the global order"


def test_every_advisory_lock_key_in_the_product_code_is_in_the_inventory():
    keys = " ".join(v["key"] for v in INVENTORY["locks"].values())
    found = {}
    for rel, text in product_files():
        for fn, prefix in LOCK_CALL.findall(text):
            found.setdefault(fn or f"'{prefix}", rel)
    assert found, "no advisory lock found: the scanner is broken"
    missing = {k: rel for k, rel in found.items() if k not in keys}
    assert not missing, f"advisory lock keys missing from docs/design/TFAI_Lock_Order.json: {missing}"
