"""Reviewer's probe for pull request #107 (round 1). Not part of the product and never to be merged. Synthetic data only.

Question: "Import the year" reads a stopped report again from the held text, which is masked, while the first reading had the raw
text. What happens for a numbered company and for an account whose name holds 8 digits? A pass means the behaviour asserted here
was observed; the observations are printed as warnings."""
import warnings

import psycopg

from .test_wp12_desk import make
from .test_wp14_payroll import clock, do, drop
from .test_wp02_intake import PDF
from .test_wui_folders import _head
from .test_year_import import BREAKS, GROUPS, NOW, REAL, SHARES, WAVE, balance, bring, firm, moved, pages, report, trial, wave


def note(text):
    warnings.warn("PROBE " + text)


def world(tmp_path_factory, name):
    w = make(tmp_path_factory.mktemp(name), name)
    clock(w, NOW)
    return w


def rename(w, co, legal):
    co["legal"] = legal
    with psycopg.connect(w["inst"].super_url(), autocommit=False) as c:
        c.execute("SET LOCAL session_replication_role = replica")
        c.execute("UPDATE tfai_company SET legal_name = %s WHERE id = %s", [legal, co["cid"]])


def shown(r):
    return f"state={r['state']} company={r.get('company')!r} failed={[(c['no'], c.get('found')) for c in r['checks'] if c['result'] == 'FAIL']}"


def stopped_by_the_earlier_program(w, co, parts):
    w["inst"].manage("migrate", "--database", "operator", "banking", "0064_papers")
    assert _head(w["inst"]) == 78
    moved(w)
    sid, _ = bring(w, co, "account transactions.pdf", parts)
    before = report(w, co, sid)
    note("before the update: " + shown(before))
    w["inst"].manage("migrate", "--database", "operator", "--noinput")
    assert _head(w["inst"]) == 79
    moved(w)
    r = do(w, co, "year_import", fiscal_year=2025)
    note(f"press: files={r['files']} again={r['again']} solved={r['solved']}")
    return sid, report(w, co, sid)


def test_probe_a_numbered_company(tmp_path_factory, bootstrapped):
    w = world(tmp_path_factory, "yprobea")
    co = firm(w, "N1")
    rename(w, co, "1000123456 Ontario Inc.")
    sid, after = stopped_by_the_earlier_program(w, co, wave(co["legal"], BREAKS))
    note("numbered company after the press: " + shown(after))
    held = w["inst"].sql("SELECT t.body FROM tfai_source_record s JOIN tfai_source_text t ON t.company_id = s.company_id AND t.sha256 = s.extracted_text_sha256 WHERE s.id = %s", [sid])[0][0]
    note("held text, name line: " + next(x for x in held.splitlines() if "Ontario Inc." in x))
    assert after["state"] == "STOPPED" and any(c["no"] == 1 and c["result"] == "FAIL" for c in after["checks"])
    # the way round: the same file once more, and a file of the same report with other bytes
    try:
        sid2, _ = drop(w, co, b"%PDF-1.4 synthetic account transactions.pdf", "account transactions.pdf", WAVE, media=PDF)
        note("the same bytes again: registered as a new source")
    except AssertionError as x:
        note("the same bytes again: " + str(x)[:300])
    sid3, _ = bring(w, co, "account transactions exported again.pdf", wave(co["legal"], BREAKS))
    fresh = report(w, co, sid3)
    note("other bytes, same report: " + shown(fresh))
    assert fresh["state"] == "USED"


def test_probe_an_account_name_with_eight_digits(tmp_path_factory, bootstrapped):
    w = world(tmp_path_factory, "yprobeb")
    co = firm(w, "D1")
    name = "Common Shares 12345678"
    GROUPS[name] = GROUPS[SHARES]
    accounts = [(name, *a[1:]) if a[0] == SHARES else a for a in REAL]
    _, after = stopped_by_the_earlier_program(w, co, wave(co["legal"], BREAKS, accounts=accounts))
    note("account with 8 digits after the press: " + shown(after))
    note("accounts of the books: " + repr(sorted(balance(w, co))))
    sid2, _ = bring(w, co, "account transactions exported again.pdf", wave(co["legal"], BREAKS, accounts=accounts))
    note("a fresh upload of the same report: " + shown(report(w, co, sid2)))
    note("accounts of the books then: " + repr(sorted(balance(w, co))))


def amounts(w, co):
    return repr({a: v for a, v in sorted(balance(w, co).items()) if v != (0, 0)})


def with_eight_digits(tmp_path_factory, tag, label):
    w = world(tmp_path_factory, tag)
    co = firm(w, label)
    name = "Common Shares 12345678"
    GROUPS[name] = GROUPS[SHARES]
    accounts = [(name, *a[1:]) if a[0] == SHARES else a for a in REAL]
    sid, after = stopped_by_the_earlier_program(w, co, wave(co["legal"], BREAKS, accounts=accounts))
    return w, co, accounts, sid, after


def test_probe_amounts_after_a_second_upload(tmp_path_factory, bootstrapped):
    w, co, accounts, _, after = with_eight_digits(tmp_path_factory, "yprobec", "D2")
    note("after the press: state=" + after["state"] + " amounts=" + amounts(w, co))
    sid2, _ = bring(w, co, "account transactions exported again.pdf", wave(co["legal"], BREAKS, accounts=accounts))
    note("after a fresh upload: " + shown(report(w, co, sid2)) + " amounts=" + amounts(w, co))


def test_probe_a_trial_balance_after_the_press(tmp_path_factory, bootstrapped):
    w, co, accounts, sid, after = with_eight_digits(tmp_path_factory, "yprobed", "D3")
    moved_by = {"Operating Account": ("5,891.50", ""), "HST Payable": ("", "104.00"), "Common Shares 12345678": ("", "5,000.00"),
                "Consulting Income": ("", "1,000.00"), "Office Supplies": ("212.50", "")}
    rows = [(a, *moved_by[a]) for a in moved_by]
    for a, v in sorted(balance(w, co).items()):
        note(f"book {a!r} {v}")
    tb, _ = bring(w, co, "trial balance.pdf", pages(trial(co["legal"], rows=rows, day="Aug 09, 2026", total=("6,104.00", "6,104.00"))))
    note("trial balance: " + shown(report(w, co, tb)))
    note("general ledger then: " + shown(report(w, co, sid)) + " second=" + repr(report(w, co, sid).get("second")))
