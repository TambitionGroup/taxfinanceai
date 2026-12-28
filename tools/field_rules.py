#!/usr/bin/env python3
"""Field rule file generator (FSD 1.0 FU-27; UI-017, R1a part in WP-01).

The field rule table ``docs/design/TFAI_PWA_Field_Rule_Table.csv`` is the design source. Its prose columns (format,
range, business rule) are not machine-readable, so this generator holds the machine form of every rule of the release
(``MACHINE`` below) and joins it with the table's identity, release, status, required flag and error message. It writes
one rule file, ``proposals/rules/tfai_field_rules.json``, that both tiers read:

* K3: ``proposals/sql/wp01_field_rules_data.sql`` (generated here: the rule file as one INSERT with the file's SHA-256)
  is run by migration ``proposals/0003_wp01_field_rules`` into ``tfai_field_rule``; ``tfai_field_valid`` and
  ``tfai_field_require`` enforce it (``E-FIELD-RULE`` with the rule ID, no state change).
* Worker: ``worker/src/field_rules.js`` wraps the same JSON for the R1a web views (validate on change and on submit).

Checks made while generating (any failure stops the generator):

1. The rule file of a release holds exactly the table rows of that release and earlier (FU-27 item 6); every such row
   has a machine form here and every machine form has a row.
2. Where the table states a pattern (``^…$`` in the format or back-end column), the machine pattern equals it, unless
   ``DEVIATIONS`` records why (a part of the rule that could not be verified from a primary source is not coded, FU-27
   item 5; ``docs/design/TFAI_WP01_Rule_Verification.md``).
3. A row with status ``TO_VERIFY`` has a ``verification`` note saying what was verified and what is not coded.

``--check`` regenerates in memory and fails when either output differs from the committed file (the build-time drift
check of UI-017; ``tests/test_wp01_field_rules.py`` runs it).
"""
from __future__ import annotations

import argparse
import csv
import hashlib
import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
TABLE = "docs/design/TFAI_PWA_Field_Rule_Table.csv"
RULE_FILE = "proposals/rules/tfai_field_rules.json"
WORKER_FILE = "worker/src/field_rules.js"
DATA_FILE = "proposals/sql/wp01_field_rules_data.sql"
RELEASES = ("R1a", "R1b", "R2", "R3", "R4", "R5", "R6")
RELEASE = "R1a"
SCHEMA = "tfai-field-rules/1"

LETTERS = "A-Za-zÀ-ÖØ-öø-ÿ"  # ASCII letters and the Latin-1 letters (accents), the same code points on both tiers
NAME = f"[{LETTERS}0-9 .,&'()/-]"  # F-010: letters, digits, space and . , & ' - ( ) /
CURRENCIES = ["CAD", "EUR", "GBP", "JPY", "USD"]  # books and accounts; documents can have every currency of tfai_currency (asserted by the test)
PROVINCES = ["AB", "BC", "MB", "NB", "NL", "NS", "NT", "NU", "ON", "PE", "QC", "SK", "YT"]
LOCATION = ["CANADA", "OUTSIDE_CANADA"]
RE_DUP_MAX = 255  # PostgreSQL regular expressions: a bound {m,n} above 255 is an invalid repetition count
AMOUNT_MAX = "999999999999.99"  # T-AMOUNT: up to 12 integer digits and 2 decimals


def text(lo: int, hi: int, cls: str = NAME) -> dict:
    if hi > RE_DUP_MAX:  # the length is checked by "max"; PostgreSQL refuses a larger repetition count
        return {"type": "text", "min": lo, "max": hi, "pattern": f"^{cls}+$"}
    return {"type": "text", "min": lo, "max": hi, "pattern": f"^{cls}{{{max(lo, 1)},{hi}}}$"}


def code(pattern: str) -> dict:
    return {"type": "code", "pattern": pattern}


def enum(*values) -> dict:
    return {"type": "enum", "values": list(values)}


def amount(signed: bool, lo: str | None, hi: str, lo_exclusive: bool = False) -> dict:
    out = {"type": "amount", "signed": signed, "max": hi}
    if lo is not None:
        out["min"] = lo
        out["min_exclusive"] = lo_exclusive
    return out


def date(not_after_today: bool = False) -> dict:
    """ISO date; "today" is the calendar day in Ontario (America/Toronto) on both tiers."""
    return {"type": "date", "not_after_today": not_after_today}


def integer(lo: int, hi: int) -> dict:
    return {"type": "int", "min": lo, "max": hi}


UUID = "^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$"
REF_FORMAT = {"TEMPLATE": "^[A-Z][A-Z0-9_]{2,40}$"}  # product template ids; every other reference is a record UUID


def ref(kind: str) -> dict:
    """A choice among existing records; K3 checks the record exists in the company (or installation)."""
    return {"type": "ref", "ref": kind, "pattern": REF_FORMAT.get(kind, UUID)}


BOOL = {"type": "bool"}
CONFIRM = {"type": "confirm"}  # a checkbox or button that must be set to confirm

MACHINE: dict[str, dict] = {
    # Generic types: the fields below use them; their own check is the base form of the type
    "T-AMOUNT": amount(True, None, AMOUNT_MAX),
    "T-DATE": date(),
    "T-TEXT": {"type": "text", "min": 0, "max": 4000, "pattern": "^[^\\u0000-\\u001f\\u007f]*$"},
    "T-INT": integer(0, 2147483647),
    # S02 company profile
    "F-010": text(1, 120),
    "F-011": text(0, 120),
    "F-012": code("^[A-Z][A-Z0-9-]{1,11}$") | {"unique": "SHORT_CODE"},
    "F-013": code("^[0-9]{9}$") | {"unique": "BN9", "identifier": True,
                                  "verification": "9 digits coded. Check digit and first digit not coded: CRA and the "
                                                  "Ontario Business Number Standard (GO-ITS 59) describe a 9-digit "
                                                  "number and publish no check-digit or first-digit rule "
                                                  "(TFAI_WP01_Rule_Verification.md §1)"},
    "F-014": code("^RC[0-9]{4}$") | {"identifier": True},
    "F-015": enum("FEDERAL", *PROVINCES),
    "F-016": date(not_after_today=True),
    "F-017": text(1, 100, f"[{LETTERS}0-9 #.,'/-]"),
    "F-018": text(1, 60, f"[{LETTERS} '.-]"),
    "F-019": enum(*PROVINCES),
    "F-020": code("^[ABCEGHJKLMNPRSTVXY][0-9][A-Z] [0-9][A-Z][0-9]$")
             | {"verification": "Format ANA NAN with one space, the 18 first letters and the first-letter province "
                                "mapping verified (Canada Post Addressing Guidelines); the exclusion of D F I O Q U "
                                "in the third and fifth positions is not stated there and is not coded "
                                "(TFAI_WP01_Rule_Verification.md §2)",
                "first_letter": {"A": ["NL"], "B": ["NS"], "C": ["PE"], "E": ["NB"], "G": ["QC"], "H": ["QC"],
                                 "J": ["QC"], "K": ["ON"], "L": ["ON"], "M": ["ON"], "N": ["ON"], "P": ["ON"],
                                 "R": ["MB"], "S": ["SK"], "T": ["AB"], "V": ["BC"], "X": ["NT", "NU"],
                                 "Y": ["YT"]}},
    "F-021": {"type": "code", "max": 254,
              "pattern": "^[A-Za-z0-9._%+-]{1,64}@[A-Za-z0-9-]{1,63}(\\.[A-Za-z0-9-]{1,63})*\\.[A-Za-z]{2,63}$"},
    "F-022": code("^[2-9][0-9]{2}[2-9][0-9]{6}$")
             | {"verification": "NANP form NXX-NXX-XXXX verified (Canadian Numbering Administrator; "
                                "TFAI_WP01_Rule_Verification.md §3)"},
    "F-023": enum(*CURRENCIES) | {"default": "CAD"},
    "F-024": enum(*LOCATION),
    "F-025": enum(*LOCATION),
    "F-026": enum(*LOCATION),
    "F-027": enum(*LOCATION),
    "F-028": text(0, 120),
    "F-029": {"type": "text", "min": 0, "max": 500, "pattern": "^[^\\u0000-\\u001f\\u007f]+$"},
    # S03 tax registration
    "F-030": BOOL, "F-031": BOOL, "F-032": BOOL,
    "F-033": amount(False, "0.00", AMOUNT_MAX),
    "F-034": amount(False, "0.00", "500000.00", lo_exclusive=True),
    "F-035": enum("MONTHLY", "QUARTERLY", "NONE")
             | {"verification": "Values and the CCPC condition for QUARTERLY coded; the instalment threshold for "
                                "NONE follows its tax-rule verification and is not coded (FU-27 item 5)"},
    "F-036": BOOL,
    "F-037": code("^RT[0-9]{4}$") | {"identifier": True},
    "F-038": date(),
    "F-039": enum("MONTHLY", "QUARTERLY", "ANNUAL"),
    "F-040": BOOL | {"verification": "Shown and stored only for ANNUAL; the instalment threshold is not coded"},
    "F-041": BOOL,
    "F-042": code("^RP[0-9]{4}$") | {"identifier": True},
    "F-043": BOOL,
    # S04 fiscal periods
    "F-050": integer(1, 12),
    "F-051": integer(1, 31),
    "F-052": date(),
    "F-053": date() | {"max_days": 371,
                       "verification": "A corporation's fiscal period may not end more than 53 weeks (371 days) "
                                       "after it began: Income Tax Act s. 249.1(1)(a) "
                                       "(TFAI_WP01_Rule_Verification.md §4)"},
    "F-054": enum("REGULAR", "SHORT", "SPECIAL"),
    "F-055": integer(2000, 2099),
    "F-056": enum("OPEN", "FINALIZED"),
    # S05 bank and card accounts, company sources and choices
    "F-060": text(1, 40, f"[{LETTERS}0-9 _-]"),
    "F-061": enum("CHEQUING", "SAVINGS", "CREDIT_CARD", "LINE_OF_CREDIT", "LOAN", "INVESTMENT"),
    "F-062": text(1, 60),
    "F-063": enum(*CURRENCIES) | {"default": "CAD"},
    "F-064": code("^[0-9]{4}$"),
    "F-065": date(not_after_today=True),
    "F-066": amount(True, None, AMOUNT_MAX),
    "F-067": enum("MONTHLY", "QUARTERLY", "OTHER"),
    "F-068": ref("SKILL_VERSION"),
    "F-069": ref("TEMPLATE"),
    # S06 extraction confirmation (web views of WP-03)
    "F-070": amount(True, None, AMOUNT_MAX),
    "F-071": date(),
    "F-073": text(1, 120),
    "F-077": CONFIRM,
    # S08 designated ledger
    "F-090": text(1, 60, NAME) | {"pattern": f"^(?!OTHER$){NAME}{{1,60}}$", "values": ["WAVE"],
                                  "other_label": "OTHER"},
    "F-096": code("^[a-z0-9][a-z0-9._:-]{0,119}$"),
    "F-097": enum("LEDGER_ENTRY_ID", "TFAI_REFERENCE_IN_MEMO"),
    "F-098": ref("LEDGER_SNAPSHOT_MAPPING"),
    # S12 reset, archive, delete (web views of WP-09a)
    "F-130": enum("RESET", "ARCHIVE", "DELETE"),
    "F-131": enum("COMPANY"),
    "F-132": ref("COMPANY"),
    "F-133": text(1, 120),
    "F-134": CONFIRM,
    # CPA authorization record (company record, SET-013)
    "F-150": text(1, 120),
    "F-151": date(),
    "F-152": date(),
    "F-153": ref("SOURCE"),
    "F-154": dict(text(0, 500), pattern="^[^\\u0000-\\u001f\\u007f]+$"),  # as F-029
    "F-155": text(1, 120),  # CPA authorization draft (SET-014), not stored
    "F-156": text(0, 120),
    # Trace view (FU-32): the reason of an attested entered figure (R1A2-REV-007)
    "F-157": dict(text(1, 500), pattern="^[^\\u0000-\\u001f\\u007f]+$"),
}

# The table's own pattern differs from the machine pattern only for these rules, each for the recorded reason.
DEVIATIONS = {
    "F-020": "positions 3 and 5 allow A-Z: the D F I O Q U exclusion is not verified from a primary source",
}

PATTERN_IN_TEXT = re.compile(r"\^[^ ;,]*\$")


def required(cell: str) -> str:
    c = cell.strip()
    if c == "Yes" or c == "Yes (fixed)":
        return "YES"
    if c in ("No", "—", ""):
        return "NO"
    return "CONDITIONAL"  # "Yes if F-030 = Yes", "Yes for tax features", "Yes to confirm", …


def data_sql(rule_file: str) -> str:
    """The rule file as one INSERT with its SHA-256: K3 holds exactly the file the Worker bundles."""
    doc = json.loads(rule_file)
    body = json.dumps(doc["rules"], ensure_ascii=False, sort_keys=True)
    if "$rules$" in body:
        raise SystemExit("field rules: the rule file contains the SQL quote tag $rules$")
    return ("-- Generated by tools/field_rules.py from proposals/rules/tfai_field_rules.json (FSD 1.0 FU-27). Do not edit.\n"
            "INSERT INTO public.tfai_field_rule (rule_id, spec, file_sha256, table_sha256, release)\n"
            f"SELECT key, value, '{hashlib.sha256(rule_file.encode('utf-8')).hexdigest()}', '{doc['table_sha256']}', "
            f"'{doc['release']}'\n  FROM jsonb_each($rules${body}$rules$::jsonb);\n")


def build(root: Path = ROOT) -> tuple[str, str]:
    raw = (root / TABLE).read_bytes()
    rows = list(csv.DictReader(raw.decode("utf-8").splitlines()))
    cut = RELEASES.index(RELEASE)
    active = [r for r in rows if r["Release"] in RELEASES[:cut + 1]]
    errors = []
    unknown = sorted({r["Release"] for r in rows} - set(RELEASES))
    if unknown:
        errors.append(f"unknown release values in the table: {unknown}")
    ids = {r["Rule_ID"] for r in active}
    for missing in sorted(ids - MACHINE.keys()):
        errors.append(f"{missing}: {RELEASE} row without a machine form")
    for extra in sorted(MACHINE.keys() - ids):
        errors.append(f"{extra}: machine form without an active {RELEASE} row")
    rules = {}
    for r in active:
        rid = r["Rule_ID"]
        m = MACHINE.get(rid)
        if m is None:
            continue
        stated = PATTERN_IN_TEXT.findall(r["Format_and_Range"] + " " + r["Backend_Enforcement"])
        if stated and "pattern" in m and m["pattern"] not in stated and rid not in DEVIATIONS:
            errors.append(f"{rid}: table pattern {stated} differs from the machine pattern {m['pattern']}")
        bounds = [int(b) for b in re.findall(r"\{(?:\d+,)?(\d+)\}", m.get("pattern", ""))]
        if bounds and max(bounds) > RE_DUP_MAX:
            errors.append(f"{rid}: pattern repetition count {max(bounds)} exceeds the PostgreSQL limit {RE_DUP_MAX}")
        if r["Status"].startswith("TO_VERIFY") and "verification" not in m:
            errors.append(f"{rid}: TO_VERIFY row without a verification note")
        rules[rid] = dict(m, id=rid, screen=r["Screen"], field=r["Field"], release=r["Release"],
                          status=r["Status"], required=required(r["Required"]), message=r["Error_Message"],
                          **({"deviation": DEVIATIONS[rid]} if rid in DEVIATIONS else {}))
    if errors:
        raise SystemExit("field rules: " + "; ".join(errors))
    doc = {"schema": SCHEMA, "release": RELEASE, "table": TABLE, "table_sha256": hashlib.sha256(raw).hexdigest(),
           "rules": dict(sorted(rules.items()))}
    rule_file = json.dumps(doc, ensure_ascii=False, indent=1, sort_keys=True) + "\n"
    worker = ("// Generated by tools/field_rules.py from proposals/rules/tfai_field_rules.json (FSD 1.0 FU-27). "
              "Do not edit.\n"
              f"export const FIELD_RULES = {rule_file.rstrip()};\n"
              "export default FIELD_RULES;\n")
    return rule_file, worker


def main(argv=None) -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("--check", action="store_true", help="fail when a committed output differs")
    args = ap.parse_args(argv)
    rule_file, worker = build()
    outputs = {RULE_FILE: rule_file, WORKER_FILE: worker, DATA_FILE: data_sql(rule_file)}
    if args.check:
        stale = [p for p, body in outputs.items()
                 if not (ROOT / p).exists() or (ROOT / p).read_text(encoding="utf-8") != body]
        if stale:
            print("field rules: out of date: " + ", ".join(stale) + " (run tools/field_rules.py)", file=sys.stderr)
            return 1
        print("field rules: up to date")
        return 0
    for p, body in outputs.items():
        (ROOT / p).parent.mkdir(parents=True, exist_ok=True)
        (ROOT / p).write_text(body, encoding="utf-8")
    print(f"field rules: wrote {RULE_FILE}, {WORKER_FILE} and {DATA_FILE} ({len(json.loads(rule_file)['rules'])} rules)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
