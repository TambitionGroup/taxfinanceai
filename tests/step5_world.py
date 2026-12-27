# Copyright 2026 the TaxFinanceAI authors
# SPDX-License-Identifier: Apache-2.0
"""One synthetic company for the tests of step 5 (TFAI-DEC-NEXT-004): its settings, its accounts, the general ledger of one fiscal year as an
export, and the statements of its bank account and its card. Invoices and statement lines count as accepted (tests/b19_world.py). Everything
is invented."""
from decimal import Decimal as D

from .b19_world import Books
from .test_wp01_settings import TAX, account, profile
from .test_wp05_chain import csv_import, new_account
from .test_wp05_match import world
from .test_wp13_invoices import export, web

Y = 2026
COA = [("1010", "Chequing", "Cash and Bank"), ("2100", "Corporate card", "Credit Card"), ("1200", "Accounts receivable", "Asset"), ("2000", "Accounts payable", "Liability"),
       ("2400", "Due to shareholder", "Liability"), ("2210", "GST/HST", "Liability"), ("2300", "Payroll remittances payable", "Liability"), ("2310", "Corporate income tax payable", "Liability"),
       ("5000", "Wages", "Operating Expense"), ("5010", "Payroll taxes", "Operating Expense"), ("5200", "Office supplies", "Operating Expense"), ("5300", "Software and services", "Operating Expense"),
       ("5400", "Meals", "Operating Expense"), ("5900", "Bank charges", "Operating Expense"), ("1500", "Computer equipment", "Asset"), ("4000", "Consulting revenue", "Income")]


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


def statement(w, acct, lines, opening="0.00", start="2026-01-01", end="2026-12-31", card=False):
    """One statement; an amount with a minus sign leaves the company, on a card it raises what is owed."""
    moved = sum((D(a) for _, _, a in lines), D(0))
    close = D(opening) + (-moved if card else moved)
    _, st = csv_import(w["bk"], acct, start, end, sorted(lines, key=lambda x: x[0]), opening, str(close))
    assert st["balance_state"] == "BALANCED", st
    return st


def company(tmp_path_factory, label, rows=(), bank=(), card=(), opening="10000.00", coa=COA, link=True, rates=()):
    inst = world(tmp_path_factory, label)
    bk = Books(inst, "INV")
    w = {"inst": inst, "bk": bk}
    w["card"] = new_account(bk, "5511", kind="CARD", name="Corporate card")
    now = web(w, "settings_get")["accepted"]
    p = profile(**{"F-010": "CO-INV Synthetic"})
    w["gst"] = p["F-013"] + "RT0001"
    accounts = [{**account(a["account_id"], last4="4321" if a["account_id"] == bk.acct else "5511"), **a} for a in now["content"]["accounts"]]
    v = inst.ok(bk.owner, "settings_submit", company_id=bk.cid, base_version_no=now["version_no"], content=dict(now["content"], profile=p, tax=dict(TAX), accounts=accounts), unresolved=[])["settings"]
    inst.ok(bk.owner, "settings_confirm", company_id=bk.cid, version_no=v["version_no"], content_sha256=v["content_sha256"])
    export(w, "Chart of Accounts\nExported 2026-12-31\nAccount Number,Account Name,Type,Status\n" + "".join(f"{c},{n},{t},Active\n" for c, n, t in coa), "CHART_OF_ACCOUNTS",
           {"code": "Account Number", "name": "Account Name", "type": "Type", "active": "Status"})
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
    return w
