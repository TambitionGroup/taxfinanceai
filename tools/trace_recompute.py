#!/usr/bin/env python3
"""Independent recomputation of traced figures (FSD 1.0 FU-32 item 5; NFR-021 criterion (4); AT-074 R1a milestone).

Reads a sample of the figure traces of a database (``tfai_figure_trace`` with its links) and recomputes each figure from
its trace alone, without the K3 trace functions:

* ``COPY@1``: the figure is the amount of the one record its trace cites. The record is read directly and its amount
  recomputed here: an extracted value's decimal text times ten to the currency exponent (``tfai_currency``), a statement
  line's amount signed by its effect, a manual record's amount. The result must equal the trace value and the figure of
  the output (the workpaper line).
* ``NEGATED@1``: the same, with the record's amount negated (an outflow shown as a positive expense).
* ``ENTERED@1``: the figure was entered by the user, citing a source document or a proposal as evidence, or as a marked
  assumption (R1A2-REV-007: a figure citing an amount-bearing record is a copy or is refused). It cannot be recomputed
  from records and is never counted as recomputed: the script checks that the trace value equals the output figure,
  that every cited record exists, that the cited records carry no amount, and that the user's attestation
  (``tfai_figure_attestation``) names the same value and currency; it reports the figure as entered and attested.
  An entered figure of a current line without that attestation is reported (``UNATTESTED``); a superseded line is
  in no output and needs none.
* ``UNVERIFIED@1``: a figure written before the copy rule that differs from the record it cites: always reported.

Usage: ``trace_recompute.py --dsn <libpq DSN> [--company <uuid>] [--sample 20] [--seed 1]``. The DSN needs to read the
trace and record tables (the test harness passes the synthetic instance's superuser DSN; on an instance, the Operator's
read-only connection). Prints one JSON object (checked, recomputed, entered, superseded_entered, mismatches) and exits 1
on any mismatch.
Synthetic data only in tests; nothing is written.
"""
from __future__ import annotations

import argparse
import json
import random
import sys
from decimal import Decimal, InvalidOperation

import psycopg

AMOUNT_KINDS = {"EXTRACTED_VALUE", "TXN_LINE", "MANUAL_RECORD"}  # a figure citing one is a copy of its amount
LINK_TABLE = {"SOURCE": "tfai_source_record", "TXN_LINE": "tfai_txn_line", "MANUAL_RECORD": "tfai_manual_record",
              "PROPOSAL": "tfai_proposal", "EXTRACTED_VALUE": "tfai_extracted_value"}


def record_amount(cur, company, kind, rid, currency):
    """The amount (minor units) the cited record carries in ``currency``, or None."""
    if kind == "EXTRACTED_VALUE":
        row = cur.execute("SELECT v.value, v.present, r.currency FROM tfai_extracted_value v "
                          "JOIN tfai_extraction_record r ON r.company_id = v.company_id AND r.id = v.record_id "
                          "WHERE v.company_id = %s AND v.id = %s", [company, rid]).fetchone()
        if not row or not row[1] or row[2] != currency:
            return None
        exp = cur.execute("SELECT exponent FROM tfai_currency WHERE code = %s", [currency]).fetchone()[0]
        try:
            amount = Decimal(row[0]) * (Decimal(10) ** exp)
        except (InvalidOperation, TypeError):
            return None
        return int(amount.to_integral_value()) if amount == amount.to_integral_value() else None
    if kind == "TXN_LINE":
        row = cur.execute("SELECT amount_minor, effect, currency FROM tfai_txn_line WHERE company_id = %s AND id = %s",
                          [company, rid]).fetchone()
        if not row or row[2] != currency:
            return None
        return row[0] if row[1] == "INCREASE" else -row[0]
    if kind == "MANUAL_RECORD":
        row = cur.execute("SELECT amount_minor, currency FROM tfai_manual_record WHERE company_id = %s AND id = %s",
                          [company, rid]).fetchone()
        return row[0] if row and row[1] == currency else None
    return None


def record_exists(cur, company, kind, rid):
    if kind == "ASSUMPTION":
        return rid is None
    table = LINK_TABLE.get(kind)
    return bool(table) and cur.execute(f"SELECT 1 FROM {table} WHERE company_id = %s AND id = %s",
                                       [company, rid]).fetchone() is not None


def check(dsn, company=None, sample=20, seed=1):
    out = {"checked": 0, "recomputed": 0, "entered": 0, "superseded_entered": 0, "mismatches": []}
    with psycopg.connect(dsn) as conn:
        conn.read_only = True
        cur = conn.cursor()
        q = ("SELECT t.company_id::text, t.id::text, t.output_id::text, t.value_minor, t.currency, t.formula, "
             "l.amount_minor, l.currency, NOT EXISTS (SELECT 1 FROM tfai_workpaper_line n WHERE n.company_id = "
             "l.company_id AND n.supersedes_id = l.id) FROM tfai_figure_trace t JOIN tfai_workpaper_line l "
             "ON l.company_id = t.company_id AND l.id = t.output_id WHERE t.output_kind = 'WORKPAPER_LINE'")
        rows = cur.execute(q + (" AND t.company_id = %s" if company else "") + " ORDER BY t.id",
                           [company] if company else []).fetchall()
        rng = random.Random(seed)
        for co, tid, out_id, value, currency, formula, line_amount, line_currency, current in (
                rng.sample(rows, min(sample, len(rows)))):
            out["checked"] += 1
            links = cur.execute("SELECT link_kind, link_id::text FROM tfai_figure_trace_link "
                                "WHERE company_id = %s AND trace_id = %s ORDER BY link_no", [co, tid]).fetchall()
            problem = None
            if not links:
                problem = "NO_LINK"
            elif (value, currency) != (line_amount, line_currency):
                problem = "OUTPUT_DIFFERS_FROM_TRACE"
            elif not all(record_exists(cur, co, k, i) for k, i in links):
                problem = "LINKED_RECORD_MISSING"
            elif formula in ("COPY@1", "NEGATED@1"):
                got = record_amount(cur, co, links[0][0], links[0][1], currency)
                if got is not None and formula == "NEGATED@1":
                    got = -got
                if len(links) != 1 or got != value:
                    problem = "RECOMPUTED_DIFFERS"
                else:
                    out["recomputed"] += 1
            elif formula == "ENTERED@1":
                att = cur.execute("SELECT value_minor, currency FROM tfai_figure_attestation "
                                  "WHERE company_id = %s AND trace_id = %s", [co, tid]).fetchone()
                if any(k in AMOUNT_KINDS for k, _ in links):
                    problem = "ENTERED_FROM_AMOUNT_RECORD"
                elif att == (value, currency):
                    out["entered"] += 1
                elif current:
                    problem = "UNATTESTED"
                else:
                    out["superseded_entered"] += 1
            elif formula == "UNVERIFIED@1":
                problem = "UNVERIFIED"
            else:
                problem = "UNKNOWN_FORMULA"
            if problem:
                out["mismatches"].append({"trace_id": tid, "output_id": out_id, "problem": problem})
    return out


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--dsn", required=True)
    ap.add_argument("--company")
    ap.add_argument("--sample", type=int, default=20)
    ap.add_argument("--seed", type=int, default=1)
    a = ap.parse_args(argv)
    res = check(a.dsn, a.company, a.sample, a.seed)
    print(json.dumps(res, sort_keys=True))
    return 1 if res["mismatches"] else 0


if __name__ == "__main__":
    sys.exit(main())
