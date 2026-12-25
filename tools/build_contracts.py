#!/usr/bin/env python3
"""One contract for every tool (WP-07; NFR-019, FU-22): written from the tool catalogue of a migrated database, checked against it.

``contracts/tools/<name>.json``  the JSON Schema of the input of one tool, with its description and whether it only reads
``worker/src/contracts.js``      the arguments that are not text, for the reader of arguments sent as JSON text (UL-023)

The database is the source: tools/list publishes tfai_tool_schema(), and tfai_contract_digest() covers the same columns. The files make a
change of a contract visible in a pull request; tests/test_wp07_contracts.py fails when a file and the database differ.

  python tools/build_contracts.py --dsn "host=... dbname=..." [--check]
"""
import argparse
import json
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
FOLDER = "contracts/tools"
WORKER = "worker/src/contracts.js"
SQL = "SELECT name, description, read_only, public.tfai_tool_schema(name) FROM public.tfai_tool ORDER BY name"


def files(rows):
    """{path: text} of every contract file, from the rows of SQL."""
    out, types = {}, {}
    for name, description, read_only, schema in rows:
        doc = {"$schema": "https://json-schema.org/draft/2020-12/schema", "$id": f"urn:taxfinanceai:tool:{name}", "title": name,
               "description": description, "x-read-only": read_only, **{k: schema[k] for k in ("type", "properties", "required", "additionalProperties") if k in schema}}
        out[f"{FOLDER}/{name}.json"] = json.dumps(doc, indent=1, ensure_ascii=False, sort_keys=False) + "\n"
        other = {k: p["type"] for k, p in sorted(schema["properties"].items()) if p["type"] != "string"}
        if other:
            types[name] = other
    lines = "".join(f"  {n}: {{ {', '.join(f'{k}: {json.dumps(t)}' for k, t in v.items())} }},\n".replace('"', "'") for n, v in sorted(types.items()))
    out[WORKER] = ("// Written by tools/build_contracts.py from the tool catalogue of the database; do not edit. For each tool, the arguments that are\n"
                   f"// not text (NFR-019, UL-023).\nexport const TYPES = {{\n{lines}}};\n")
    return out


def differences(rows, root=ROOT):
    """What is on disk and not what the database says: [(path, 'missing' | 'changed' | 'left over')]."""
    want = files(rows)
    have = {str(p.relative_to(root)) for p in (root / FOLDER).glob("*.json")}
    out = [(p, "left over") for p in sorted(have - set(want))]
    for path, text in want.items():
        f = root / path
        if not f.is_file():
            out.append((path, "missing"))
        elif f.read_text(encoding="utf-8") != text:
            out.append((path, "changed"))
    return out


def main():
    import psycopg
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--dsn", required=True)
    ap.add_argument("--check", action="store_true")
    args = ap.parse_args()
    with psycopg.connect(args.dsn) as c:
        rows = c.execute(SQL).fetchall()
    diff = differences(rows)
    if args.check:
        for path, what in diff:
            print(f"{what}: {path}")
        return 1 if diff else 0
    for path, what in diff:
        if what == "left over":
            (ROOT / path).unlink()
        else:
            (ROOT / path).parent.mkdir(parents=True, exist_ok=True)
            (ROOT / path).write_text(files(rows)[path], encoding="utf-8")
    print(f"{len(rows)} tools, {len(diff)} files written")
    return 0


if __name__ == "__main__":
    sys.exit(main())
