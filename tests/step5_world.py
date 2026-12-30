# Copyright 2026 the TaxFinanceAI authors
# SPDX-License-Identifier: Apache-2.0
"""One synthetic company for the tests of step 5 (TFAI-DEC-NEXT-004): its settings, its accounts, the general ledger of one fiscal year as an
export, and the statements of its bank account and its card. Invoices and statement lines count as accepted (tests/b19_world.py). Everything
is invented."""
import uuid
from datetime import datetime, timedelta, timezone
from decimal import Decimal as D

from .b19_world import Books
from .coa_seed import NO_CHART
from .test_wp01_settings import TAX, account, profile
from .test_wp02_intake import at
from .test_wp05_chain import csv_import, new_account
from .test_wp05_match import world
from .test_wp13_invoices import export, web

Y = 2026
AFTER = datetime(2027, 3, 10, 15, tzinfo=timezone.utc)  # a day on which the fiscal year is over
COA = [("1010", "Chequing", "Cash and Bank"), ("2100", "Corporate card", "Credit Card"), ("1200", "Accounts receivable", "Asset"), ("2000", "Accounts payable", "Liability"),
       ("2400", "Due to shareholder", "Liability"), ("2210", "GST/HST", "Liability"), ("2300", "Payroll remittances payable", "Liability"), ("2310", "Corporate income tax payable", "Liability"),
       ("5000", "Wages", "Operating Expense"), ("5010", "Payroll taxes", "Operating Expense"), ("5200", "Office supplies", "Operating Expense"), ("5300", "Software and services", "Operating Expense"),
       ("5400", "Meals", "Operating Expense"), ("5900", "Bank charges", "Operating Expense"), ("1500", "Computer equipment", "Asset"), ("3500", "Common shares", "Equity"), ("4000", "Consulting revenue", "Income")]


def ledger_csv(rows, coa=COA, start="2026-01-01", end="2026-12-31"):
    """rows: (date, description, {account: signed amount, debit positive}); every entry balances."""
    out = [f"Synthetic\nAccount Transactions (General Ledger)\nDate Range: {start} to {end}\n", "Account Number,Date,Description,Debit,Credit"]
    for _, text, amounts in rows:
        assert sum(D(v) for v in amounts.values()) == 0, text
    for code, _, _ in coa:
        for day, text, amounts in rows:
            if code in amounts and start <= day <= end:
                v = D(amounts[code])
                out.append(f"{code},{day},{text},{v if v > 0 else ''},{-v if v < 0 else ''}")
    return "\n".join(out) + "\n"


def ledger(w, rows, **kw):
    return export(w, ledger_csv(rows, **kw), "GL_DETAIL", {"account": "Account Number", "date": "Date", "description": "Description", "debit": "Debit", "credit": "Credit"})


def trial_balance(w, rows, opening="10000.00", coa=COA, end="2026-12-31", extra=None):
    """The trial balance of the last day: the money that was there at the start, the rows of the ledger, and what is added on top of them."""
    v = {c: D(0) for c, _, _ in coa}
    for amounts in [{"1010": opening, "3500": "-" + opening}, extra or {}] + [a for day, _, a in rows if day <= end]:
        for c, a in amounts.items():
            v[c] += D(a)
    names = {c: n for c, n, _ in coa}
    text = "Account Code,Account,Debit,Credit\n" + "".join(f"{c},{names[c]},{x if x > 0 else ''},{-x if x < 0 else ''}\n" for c, x in sorted(v.items()) if x) + ",Total,,\n"
    src = w["inst"].register(w["bk"].usr, w["bk"].cid, text.encode(), f"trial balance {uuid.uuid4().hex[:6]}.csv", "text/csv", kind="LEDGER_SNAPSHOT")
    r = w["inst"].call(w["bk"].owner, "trial_balance_import", company_id=w["bk"].cid, source_id=src, as_of=end, columns={"account": "Account Code", "name": "Account", "debit": "Debit", "credit": "Credit"})
    assert r["ok"], r


def chart(w, coa=COA, codes=None):
    head = {"code": "Account Number", "name": "Account Name", "type": "Type", "active": "Status", **({"gifi": "GIFI"} if codes else {})}
    export(w, "Chart of Accounts\nExported 2026-12-31\n" + ",".join(head.values()) + "\n" + "".join(f"{c},{n},{t},Active{',' + codes.get(c, '') if codes else ''}\n" for c, n, t in coa), "CHART_OF_ACCOUNTS", head)


def later(w, days=2):
    w["now"] = w.get("now", AFTER) + timedelta(days=days)
    at(w["inst"], w["now"])


PAPERS = {"tfai_paper_points": ("p_company uuid, per public.tfai_fiscal_period", "SETOF jsonb", "SELECT NULL::jsonb WHERE false"),
          "tfai_paper_package": ("p_company uuid, p_user bigint, per public.tfai_fiscal_period", "jsonb", "SELECT ''[]''::jsonb")}


def no_papers(inst, on=True):
    """The world of the tests that are about something else than the CPA papers of step 5: no account waits for a paper, and the package holds what it
    held before. The papers have their own tests in tests/test_papers.py, without this. on=False brings the functions back as delivered."""
    for name, (args, gives, body) in PAPERS.items():
        kept = inst.__dict__.setdefault("_papers", {})
        if name not in kept:
            kept[name] = inst.sql("SELECT pg_get_functiondef(p.oid) FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND p.proname = %s", [name])[0][0]
        inst.sql(f"CREATE OR REPLACE FUNCTION public.{name}({args}) RETURNS {gives} LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS '{body}'" if on else kept[name])
    return inst


def statement(w, acct, lines, opening="0.00", start="2026-01-01", end="2026-12-31", card=False):
    """One statement; an amount with a minus sign leaves the company, on a card it raises what is owed."""
    moved = sum((D(a) for _, _, a in lines), D(0))
    close = D(opening) + (-moved if card else moved)
    _, st = csv_import(w["bk"], acct, start, end, sorted(lines, key=lambda x: x[0]), opening, str(close))
    assert st["balance_state"] == "BALANCED", st
    return st


def company(tmp_path_factory, label, rows=(), bank=(), card=(), opening="10000.00", coa=COA, link=True, rates=(), lines=True, balance=False, codes=None, tax=None, inst=None, name="INV", charted=True, **settled):
    """lines=False: a person confirms the lines of the statements. balance=True: the year is over, and its trial balance is there. codes: the CRA code
    of each account that has one; tax: the tax settings that differ; settled: the answers of the profile that differ.
    inst and name: a further company, in an installation that is there. charted=False: its ledger exports no chart of accounts."""
    inst = inst or world(tmp_path_factory, label, lines=lines)
    bk = Books(inst, name)
    w = {"inst": inst, "bk": bk}
    w["card"] = new_account(bk, "5511", kind="CARD", name="Corporate card")
    now = web(w, "settings_get")["accepted"]
    p = profile(**{"F-010": f"CO-{name} Synthetic", **settled})
    w["gst"] = p["F-013"] + "RT0001"
    accounts = [{**account(a["account_id"], last4="4321" if a["account_id"] == bk.acct else "5511"), **a, "F-066": opening if a["account_id"] == bk.acct else "0.00"} for a in now["content"]["accounts"]]
    v = inst.ok(bk.owner, "settings_submit", company_id=bk.cid, base_version_no=now["version_no"], content=dict(now["content"], profile=p, tax={k: x for k, x in {**TAX, "F-038": max(TAX["F-038"], p["F-016"]), **(tax or {})}.items() if x is not None}, accounts=accounts), unresolved=[])["settings"]
    inst.ok(bk.owner, "settings_confirm", company_id=bk.cid, version_no=v["version_no"], content_sha256=v["content_sha256"])
    if charted:
        chart(w, coa, codes)
    else:
        NO_CHART.add(str(bk.cid))
    if link:
        inst.dok(bk.owner, "reconciliation_rules_set", company_id=bk.cid, reason="Synthetic reconciliation rules", rules={
            "tolerances": {}, "ledger_accounts": {bk.acct: "1010", w["card"]: "2100"}, "fx_rates": []})
    if rates:
        inst.bank_rates(*rates)
    if rows:
        ledger(w, rows, coa=coa)
    if bank is not None:
        statement(w, bk.acct, list(bank), opening)
    if card is not None:
        statement(w, w["card"], list(card), card=True)
    if balance:
        w["now"] = AFTER
        at(inst, AFTER)
        trial_balance(w, rows, opening, coa)
    return w
