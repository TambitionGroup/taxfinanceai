"""The synthetic chart of accounts of the test companies (R1B-REV-005).

Since WP-06 the chart-of-accounts check fails closed: a proposal version, a ledger correction request or a posting
instruction that names an account is refused (E-ACCOUNT-UNMAPPED, rule NO_CHART_OF_ACCOUNTS) while the company has no
chart of accounts. The suites written before WP-06 name synthetic accounts without importing a chart. The test clients
(``tests.mcp.call`` and ``tests.b19_world.Inst.call``) therefore import a synthetic chart through the product path (a
registered LEDGER_SNAPSHOT source and ``ledger_report_import``), as the user would before working:

- the first time a company calls one of SEED_TOOLS, a chart of ACCOUNTS plus the "code" or "code name" accounts the
  call names;
- when a later call names an account that chart lacks, a newer chart with the union, but only while the current chart
  is still the one this module imported (a test's own chart is never extended).

A test that exercises the absent chart names its company in NO_CHART; the codes in NEVER are never added. The product check is unchanged by this module.
Synthetic data only."""
import re
import uuid

# the accounts the synthetic books post to, and those of the synthetic Skill adapters (skills/adapters.py), whose
# drafts are also written outside the test clients; codes are unique in a chart, so each code has one name
ACCOUNTS = [("1000", "Bank"), ("1010", "Chequing"), ("1020", "Savings"), ("1030", "USD Bank"), ("1040", "JPY Bank"),
            ("1200", "Receivables"), ("2100", "Payable"), ("2200", "HST Payable"), ("4000", "Revenue"),
            ("6100", "Fees"), ("6200", "Office"), ("6300", "Travel"), ("6400", "Software"), ("6900", "Uncategorized")]
AS_OF = "2025-12-31"  # older than any chart a test imports itself: a test's own chart is the current one
COLS = {"code": "Account Number", "name": "Account Name", "type": "Type", "active": "Status"}
SEED_TOOLS = {"proposal_create", "proposal_revise", "ledger_change_request", "task_create", "task_run_start",
              "task_run_result", "task_run_result_manual", "posting_instructions", "supplier_document_register",
              "cpa_adjustment_record", "supplier_document_propose", "supplier_document_classify"}
ACCOUNT_KEYS = {"account", "debit_account", "credit_account", "tax_account", "offset_account"}
_CODE = re.compile(r"^\s*(\d{2,8})(?:\s+(\S.*?))?\s*$")
NO_CHART = set()  # company ids (text) whose test needs the absent chart
NEVER = {"9999", "5999"}  # the codes tests name as accounts outside every chart: never added
_SEEDED = {}  # company id (text) -> (report id of the chart this module imported, its accounts {code: name})


def named(inp):
    """The "code" or "code name" accounts a tool input names, anywhere in it: {code: name or None}."""
    out = {}

    def walk(x):
        if isinstance(x, dict):
            for k, v in x.items():
                if k in ACCOUNT_KEYS and isinstance(v, str) and _CODE.match(v):
                    code, name = _CODE.match(v).groups()
                    if name or code not in out:
                        out[code] = name
                else:
                    walk(v)
        elif isinstance(x, list):
            for v in x:
                walk(v)
    walk(inp)
    return out


def _current(sql, cid):
    if not sql("SELECT to_regclass('public.tfai_ledger_report') IS NOT NULL", None)[0][0]:
        return False, None  # an instance below WP-06: there is no chart to seed
    rows = sql("SELECT id::text FROM tfai_ledger_report WHERE company_id = %s::uuid AND kind = 'CHART_OF_ACCOUNTS'"
               " AND account_code IS NULL ORDER BY as_of DESC, seq DESC LIMIT 1", [cid])
    return True, (rows[0][0] if rows else None)


def _type(code):
    return {"1": "Asset", "2": "Liability", "3": "Equity", "4": "Income"}.get(code[0], "Expense")


def plan(tool, inp, sql):
    """The chart to import before this call (CSV bytes and its accounts), or None."""
    cid = inp.get("company_id")
    if tool not in SEED_TOOLS or not cid or str(cid) in NO_CHART:
        return None
    cid = str(cid)
    schema, current = _current(sql, cid)
    if not schema:
        return None
    want = {c: n for c, n in named(inp).items() if c not in NEVER}
    if current is None:
        accounts = dict(ACCOUNTS)
    elif cid in _SEEDED and _SEEDED[cid][0] == current:
        accounts = dict(_SEEDED[cid][1])
        if all(c in accounts and (n is None or accounts[c] == n) for c, n in want.items()):
            return None
    else:
        return None  # the company's own chart: never touched
    for c, n in want.items():
        if n is not None or c not in accounts:
            accounts[c] = n or f"Account {c}"
    csv = (f"Chart of Accounts\nExported {AS_OF}\nAccount Number,Account Name,Type,Status\n"
           + "".join(f"{c},{n},{_type(c)},Active\n" for c, n in sorted(accounts.items()))).encode()
    return csv, accounts


def seeded(sql, cid, accounts):
    """Record the chart this module just imported for the company."""
    _SEEDED[str(cid)] = (_current(sql, str(cid))[1], accounts)


def name():
    return f"coa-seed-{uuid.uuid4().hex[:8]}.csv"


def remove_seeded(super_url):
    """Test only: take away the charts this module imported in one instance (their lines and reports, and the parser's
    text basis on their sources), so that a migration reverse test reaches the guard of the migration it tests. The WP-06 report reverse keeps refusing while
    any report of its kinds exists (E-LEDGER-HISTORY); a test that keeps its charts asserts that refusal."""
    import psycopg
    with psycopg.connect(super_url, autocommit=True) as c:
        c.execute("SET session_replication_role = replica")
        rows = c.execute("SELECT id, source_id FROM tfai_ledger_report WHERE kind = 'CHART_OF_ACCOUNTS' AND "
                         "as_of = %s::date", [AS_OF]).fetchall()
        ids, sources = [r[0] for r in rows], [r[1] for r in rows]
        c.execute("DELETE FROM tfai_coa_line WHERE report_id = ANY(%s)", [ids])
        c.execute("DELETE FROM tfai_ledger_report WHERE id = ANY(%s)", [ids])
        # their CSV sources stay registered; only the text decoding the WP-03 parser recorded on them is cleared
        c.execute("UPDATE tfai_source_record SET text_basis = NULL WHERE id = ANY(%s)", [sources])
    for cid in [k for k, v in _SEEDED.items() if v[0] in {str(i) for i in ids}]:
        del _SEEDED[cid]
