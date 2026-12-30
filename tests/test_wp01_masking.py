"""WP-01 account numbers and tax identifiers (FSD 1.0 FU-3 item 5, Annex B §4 "Account numbers"; NFR-020; OD-054).

Seeded leak test on an isolated synthetic instance (tests/b19_world.Inst): synthetic bank account numbers of 8 to 12
digits generated for this run and published Luhn-valid test card numbers, written plain, with spaces and with dashes;
two accounts ending 0042 at different institutions; a company BN9 with program accounts RT0001 and RP0001; a BN15 in
free text. After CSV statement intake, a manual record, an exception raised and resolved, the settings (note and
aliases), a CPA authorization record and an encrypted backup, the scan reads every table of the instance, the server
log written meanwhile, the Operator command output and the decrypted backup.

Nothing is excluded from the scan. Until WP-03 the rows of tfai_source_text that were the verbatim text of a text source
were skipped (review finding WP01-REV-001, a deviation recorded by the Owner on 2026-12-17); WP-03 increment B stores
the text of a text original masked (text_basis ORIGINAL_MASKED, TFAI_WP03_Build_Note D-7), so every row is scanned and
the deviation is closed. Deferred by the WP-01 plan: PDF and image documents (WP-03), the BN15 declared field F-076 on supplier invoices (R1b), the
TFAI-BACKUP-3 backup (WP-09a)."""
import json
import os
import random
import re
import secrets
import subprocess
import tarfile
import uuid
from pathlib import Path

import psycopg
import pytest

from .b19_world import Inst, age_keys
from .conftest import super_sql, synth_email
from .test_b05_banking import BANK_MAP
from .test_b07_ledger import KEY_ONLY
from .test_wp01_settings import TAX, account, bn9, fiscal, ledger, profile, short_code

ROOT = Path(__file__).resolve().parent.parent

# The tokens kept as written and a run of 8 or more digits (separators allowed): the Python twin of
# tfai_mask_kept() and tfai_digit_runs() (sources/sql/wp01_masking.sql), checked against them below.
KEPT = re.compile(r"(?<![0-9A-Za-z-])[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}"
                  r"(?![0-9A-Za-z-])"
                  r"|(?<![0-9-])[0-9]{4}-(?:0[1-9]|1[0-2])-(?:0[1-9]|[12][0-9]|3[01])(?![0-9]|-[0-9])"
                  r"|(?<![0-9])[0-9]{9}RT[0-9]{4}(?![0-9])"
                  r"|(?<![0-9A-Za-z])(?:[0-9a-f]{64}|[0-9a-f]{40})(?![0-9A-Za-z])")
RUN8 = re.compile(r"(?<![0-9])[0-9](?:[ -]?[0-9]){7,}")  # greedy with nothing after it: the whole run
AMOUNT_RUN = re.compile(r"[0-9]{8,12}|[0-9]{1,3}(?: [0-9]{3}){2,3}")  # tfai_mask_amount(): the integer part
AMOUNT_AFTER = re.compile(r"[.,][0-9]{1,2}(?![0-9]|[.,][0-9])")  # and the decimals that end the number

VECTORS = [  # (written, stored)
    ("Transfer from 000123456789 paid", "Transfer from ****6789 paid"),
    ("Card 4111 1111 1111 1111", "Card ****1111"),
    ("Card 5555-5555-5555-4444.", "Card ****4444."),
    ("transit 12345678", "transit ****5678"),  # 8 digits: masked
    ("ref 1234567", "ref 1234567"),  # 7 digits: kept
    ("GST/HST 123456789RT0001 supplier", "GST/HST 123456789RT0001 supplier"),  # a BN15 is kept
    ("payroll 123456789RP0001", "payroll ****6789RP0001"),  # only the BN15 form is kept in free text
    ("BN 123456789", "BN ****6789"),  # a bare business number in free text is masked (kept in F-013)
    ("from 2026-01-01 to 2026-01-31", "from 2026-01-01 to 2026-01-31"),  # ISO dates
    ("compact 20260131", "compact ****0131"),
    ("record 3f2b8c1e-0a4d-4e5f-9a6b-7c8d9e0f1a2b", "record 3f2b8c1e-0a4d-4e5f-9a6b-7c8d9e0f1a2b"),  # a UUID
    ("sha256 9f86d081884c7d659a2feaa0c55ad015a3bf4f1b2b0b822cd15d6c15b0f00a08",
     "sha256 9f86d081884c7d659a2feaa0c55ad015a3bf4f1b2b0b822cd15d6c15b0f00a08"),  # a hex digest
    ("amount 12345678.90 and 1,234,567.00", "amount 12345678.90 and 1,234,567.00"),  # amounts
    ("call 416-555-0199", "call ****0199"),
    ("a 11112222 b 3333-4444", "a ****2222 b ****4444"),
    ("1234  5678", "1234  5678"),  # two separators: two short runs
    ("Acct12345678x", "Acct****5678x"),
    # WP01-REV-002: a run is whole and is masked next to a full stop or a comma; only a plain amount is kept
    ("Acct No.12345678 closed", "Acct No.****5678 closed"),
    ("acct,12345678,paid", "acct,****5678,paid"),
    ("ref.123456789012.", "ref.****9012."),
    ("paid to 12345678.", "paid to ****5678."),
    ("rate 1.23456789", "rate 1.****6789"),
    ("total 12 345 678,90 $", "total 12 345 678,90 $"),  # thousands grouped by spaces, two decimals
    ("total 123456789012.5", "total 123456789012.5"),  # 12 digits and one decimal
    ("card 4111111111111111.00", "card ****1111.00"),  # longer than 12 digits: not an amount
    ("card 4111 1111 1111 1111.00", "card ****1111.00"),  # grouped by fours: not an amount
    ("acct 1234 5678 9012.50", "acct ****9012.50"),  # never shortened to make an amount
    ("value 12345678.901", "value ****5678.901"),  # three decimals: not an amount
    ("value 12345678.90.12", "value ****5678.90.12"),  # the number does not end after the decimals
    ("value 12345678,9012", "value ****5678,9012"),
    ("", ""),
]
NAMES = [  # tfai_mask_name(): the values that are read from a document
    # the name of a numbered company is kept whole; only with a place and a legal form (go-live 1)
    ("1000123456 Ontario Inc.", "1000123456 Ontario Inc."),
    ("PAID 9123-4567 QU\u00c9BEC INC", "PAID 9123-4567 QU\u00c9BEC INC"),
    ("12345678 Canada Ltd, acct 12345678", "12345678 Canada Ltd, acct ****5678"),
    ("acct 12345678 1000123456 Ontario Inc.", "acct ****3456 Ontario Inc."),  # two numbers side by side: masked
    ("12345678 Ontario branch", "****5678 Ontario branch"),
    ("12345678901 Ontario Inc.", "****8901 Ontario Inc."),
]
TEST_CARDS = ("4111111111111111", "5555555555554444", "4012888888881881")  # published Luhn-valid test numbers


def luhn(number):
    total = 0
    for i, ch in enumerate(reversed(number)):
        d = int(ch) * (2 if i % 2 else 1)
        total += d - 9 if d > 9 else d
    return total % 10 == 0


def kept_runs(text):
    text = KEPT.sub(" ", text)
    return [m.group(0) for m in RUN8.finditer(text)
            if not (AMOUNT_RUN.fullmatch(m.group(0)) and AMOUNT_AFTER.match(text, m.end()))]


def grouped(num, sep):
    return sep.join(num[i:i + 4] for i in range(0, len(num), 4))


def forms(num):
    return {num, grouped(num, " "), grouped(num, "-")}


def found(num, text):
    """An exact search for a seeded number in any written form, and in the text with its separators removed."""
    return any(f in text for f in forms(num)) or num in re.sub(r"[ -]", "", text)


def window(num, text):
    """Where a seeded number was found (for the failure message)."""
    for f in sorted(forms(num), key=len, reverse=True):
        at = text.find(f)
        if at >= 0:
            return text[max(0, at - 60):at + len(f) + 20]
    return "(found with separators removed)"


def strings(value, path=""):
    """Every string of a JSON value (keys and values), with its key path."""
    if isinstance(value, str):
        yield path, value
    elif isinstance(value, dict):
        for k, v in value.items():
            yield f"{path}/{k}", k
            yield from strings(v, f"{path}/{k}")
    elif isinstance(value, list):
        for v in value:
            yield from strings(v, f"{path}[]")


# ---------------------------------------------------------------- the masking step (FU-3 item 5)
@pytest.mark.req("NFR-020")
def test_the_masking_step_and_the_run_scan_agree_on_every_written_form(bootstrapped):
    for written, stored in VECTORS:
        assert super_sql("SELECT tfai_mask_digits(%s)", [written])[0][0] == stored, written
        assert super_sql("SELECT tfai_mask_digits(%s)", [stored])[0][0] == stored  # idempotent
        assert super_sql("SELECT tfai_digit_runs(%s)", [written])[0][0] == kept_runs(written), written
        assert kept_runs(stored) == [], stored  # what the step writes passes the scan
    assert super_sql("SELECT tfai_mask_digits(NULL)")[0][0] == ""
    for written, stored in NAMES + VECTORS:
        assert super_sql("SELECT tfai_mask_name(%s)", [written])[0][0] == stored, written
        assert super_sql("SELECT tfai_mask_name(%s)", [stored])[0][0] == stored
    assert super_sql("SELECT tfai_mask_name(NULL)")[0][0] == ""
    assert super_sql("SELECT tfai_mask_digits('1000123456 Ontario Inc.')")[0][0] == "****3456 Ontario Inc."  # the registered parser is as it was
    assert all(luhn(c) and len(c) == 16 for c in TEST_CARDS) and not luhn("4111111111111112")


# ---------------------------------------------------------------- the seeded world
@pytest.fixture(scope="module")
def world(tmp_path_factory, bootstrapped):
    tmp = tmp_path_factory.mktemp("nfr020")
    inst = Inst("nfr20", tmp).install()
    pw = tmp / "first.pw"
    pw.write_text(secrets.token_urlsafe(18))
    log = Path(os.environ["TFAI_PG_LOG"]) if os.environ.get("TFAI_PG_LOG") else None
    log0 = log.stat().st_size if log and log.exists() else None
    out = [inst.manage("tfai_bootstrap", "--email", synth_email("first-nfr20"), "--password-file", str(pw)).stdout]
    owner = inst.user("owner-nfr20")
    out.append(inst.manage("tfai_entitlement", "--email", owner["email"], "--grant", "COMPANY_CREATE").stdout)
    cid = inst.ok(owner, "company_create", legal_name="CO-N Synthetic Ltd")["company_id"]
    banks = [str(random.randint(10 ** (n - 1), 10 ** n - 1)) for n in (8, 9, 10, 11, 12)]
    w = {"i": inst, "owner": owner, "cid": cid, "banks": banks, "cards": TEST_CARDS, "bn9": bn9(),
         "bn15": bn9() + "RT0001", "tmp": tmp, "log": log, "log0": log0, "out": out}
    a_id, b_id = str(uuid.uuid4()), str(uuid.uuid4())
    lmap = inst.ok(owner, "mapping_create", company_id=cid, kind="LEDGER_SNAPSHOT", spec=KEY_ONLY)["mapping_id"]
    content = {"profile": profile(**{"F-013": w["bn9"]}), "tax": dict(TAX), "fiscal": fiscal(), "ledger": ledger(lmap),
               "accounts": [account(a_id, "0042", "Operating", "Synthetic Bank A"),
                            account(b_id, "0042", "Reserve", "Synthetic Bank B")],
               "notes": {"F-029": f"Old account {grouped(banks[0], '-')} closed in 2025"}}
    w["refused_alias"] = inst.call(owner, "settings_submit", company_id=cid, base_version_no=0, unresolved=[],
                                   content=dict(content, accounts=[account(a_id, "0042", f"Ops {banks[1]}")]))
    v1 = inst.ok(owner, "settings_submit", company_id=cid, base_version_no=0, content=content, unresolved=[])["settings"]
    inst.ok(owner, "settings_confirm", company_id=cid, version_no=v1["version_no"], content_sha256=v1["content_sha256"])
    w.update(a=a_id, b=b_id, content=content)
    w["smap"] = inst.ok(owner, "mapping_create", company_id=cid, kind="STATEMENT", spec=BANK_MAP)["mapping_id"]
    rows = [("2026-01-05", f"Transfer from {banks[0]}", "250.00", "R1"),
            ("2026-01-06", f"Wire to {grouped(banks[2], ' ')}", "-50.00", "R2"),
            ("2026-01-07", f"Payment card {grouped(TEST_CARDS[0], '-')}", "-20.00", "R3"),
            ("2026-01-08", f"Payment card {grouped(TEST_CARDS[1], ' ')}", "-10.00", "R4"),
            ("2026-01-09", f"Account {banks[4]}", "-5.00", banks[3]),
            ("2026-01-10", f"GST/HST {w['bn15']} supplier", "-15.00", "R6"),
            ("2026-01-11", f"Business number {w['bn9']}", "-1.00", "R7")]
    csv = ("date,description,amount,ref\n" + "".join(",".join(r) + "\n" for r in rows)).encode()
    w["src_a"] = inst.register(owner, cid, csv, f"statement-{banks[1]}.csv", "text/csv")
    w["state0"] = inst.sql("SELECT processing_state FROM tfai_source_record WHERE id = %s", [w["src_a"]])[0][0]
    imp = dict(company_id=cid, source_id=w["src_a"], mapping_id=w["smap"], period_start="2026-01-01",
               period_end="2026-01-31", opening="1000.00", closing="1149.00")
    w["ambiguous"] = inst.call(owner, "statement_import", account_last4="0042", **imp)
    w["state1"] = inst.sql("SELECT processing_state FROM tfai_source_record WHERE id = %s", [w["src_a"]])[0][0]
    w["statements_after_hold"] = inst.sql("SELECT count(*) FROM tfai_statement WHERE source_id = %s", [w["src_a"]])[0][0]
    w["unknown_last4"] = inst.call(owner, "statement_import", account_last4="0043", **imp)
    w["bad_last4"] = inst.call(owner, "statement_import", account_last4=banks[0], **imp)
    w["st_a"] = inst.ok(owner, "statement_import", account_last4="0042", institution="synthetic bank a", **imp)
    csv_b = f"date,description,amount,ref\n2026-01-15,Interest {grouped(TEST_CARDS[2], ' ')},1.00,B1\n".encode()
    w["src_b"] = inst.register(owner, cid, csv_b, "statement-reserve.csv", "text/csv")
    w["st_b"] = inst.ok(owner, "statement_import", company_id=cid, source_id=w["src_b"], account_last4="0042",
                        institution="Synthetic Bank B", mapping_id=w["smap"], period_start="2026-01-01",
                        period_end="2026-01-31", opening="0.00", closing="1.00")
    # manual record, exception raised and resolved
    w["manual"] = inst.ok(owner, "manual_record_create", company_id=cid, source_id=w["src_a"], date="2026-01-20",
                          amount="12.00", currency="CAD", description=f"Cheque from {grouped(TEST_CARDS[0], ' ')}")
    w["exc"] = inst.ok(owner, "exception_raise", company_id=cid, subject_type="SOURCE", subject_id=w["src_a"],
                       code="BANK_DETAIL_CHANGE", note=f"New account {grouped(banks[2], '-')} asked by email")
    inst.ok(owner, "exception_resolve", company_id=cid, exception_id=w["exc"]["exception_id"],
            reason=f"Verified account {banks[3]}", evidence=f"Call log {grouped(banks[4], ' ')}")
    # WP01-REV-003: exception text is masked by the tables, whatever writes it: a note sent as a JSON number, the
    # resolution of a manual match (R0 stored it as typed), and a statement that writes the table directly
    w["exc_num"] = inst.call(owner, "exception_raise", company_id=cid, subject_type="SOURCE", subject_id=w["src_a"],
                             code="BANK_DETAIL_CHANGE", note=int(banks[1]))
    lines = [str(r[0]) for r in inst.sql("SELECT id FROM tfai_txn_line WHERE statement_id = %s ORDER BY line_no",
                                         [w["st_a"]["statement_id"]])]
    w["match"] = inst.ok(owner, "match_create", company_id=cid, left_type="TXN_LINE", left_id=lines[0],
                         right_type="TXN_LINE", right_id=lines[1])
    inst.ok(owner, "match_resolve", company_id=cid, match_id=w["match"]["match_id"],
            reason=f"Agreed with account {banks[0]}", evidence=f"Letter {grouped(banks[1], ' ')}")
    w["direct"] = str(uuid.uuid4())
    inst.sql("INSERT INTO tfai_exception (id, company_id, code, risk, subject_type, subject_id, evidence_refs, "
             "raised_by_kind, raised_by_id, status, raised_at, resolution_reason, resolution_evidence) "
             "VALUES (%s, %s, 'UNTRUSTED_REQUEST', 'MEDIUM', 'SOURCE', %s, %s, 'SYSTEM', NULL, 'OPEN', now(), '', '')",
             [w["direct"], cid, w["src_a"], json.dumps({"reason": f"Seen {grouped(TEST_CARDS[1], '-')}",
                                                        "rules": ["synthetic"]})])
    # CPA authorization record (SET-013): its note is masked, a reference holding a number is refused
    doc = inst.register(owner, cid, b"Synthetic signed CPA authorization\n", "cpa-authorization.txt")
    w["doc"] = doc
    # derived text of a document (host path, not a verbatim original): stored masked, and scanned like any other row
    res = inst.drive.verify(owner, cid, b"%PDF synthetic notice", "notice.pdf", media="application/pdf",
                            text=f"Please use account {grouped(banks[4], '-')} from now on")
    assert res["ok"], res
    w["pdf"] = res["source_id"]
    cpa = dict(company_id=cid, document_source_id=doc, effective_from="2026-01-01")
    w["refused_reference"] = inst.call(owner, "cpa_authorization_record", reference=f"AUTH {banks[0]}", **cpa)
    w["cpa"] = inst.ok(owner, "cpa_authorization_record", reference="AUTH-2026-01",
                       note=f"Fees debited from {grouped(banks[1], ' ')}", **cpa)
    # the encrypted backup (R0 Operator command, in maintenance) and its decrypted copy
    out.append(inst.manage("tfai_maintenance", "--on").stdout)
    key, pub = age_keys(tmp)
    archive = tmp / "nfr020.tfai.age"
    res = inst.manage("tfai_backup", "--out", str(archive), "--recipient", pub)
    out += [res.stdout, res.stderr]
    out.append(inst.manage("tfai_maintenance", "--off").stdout)
    plain = tmp / "nfr020.tar"
    subprocess.run(["age", "-d", "-i", str(key), "-o", str(plain), str(archive)], check=True, capture_output=True)
    with tarfile.open(plain) as t:
        w["backup"] = {m.name: t.extractfile(m).read().decode("utf-8") for m in t.getmembers() if m.isfile()}
    w["seeds"] = banks + list(TEST_CARDS)
    return w




# Run scan (b): free text only. Not free text, and never written by the masking step: the declared identifier fields
# (FU-3 item 5), the locator and digest fields of the custody design (Drive file, folder and revision ids, folder
# chains, SHA-256 and MD5 values, commits), the credential stores (password hashes, the secret sentinel), and the
# sign-in name of an account (auth_user e-mail and username): an account identifier, not business text; the synthetic
# ones end in random hex that can form an 8-digit run (whole-suite CI run at beb1908). The seeded search still reads them.
IDENTIFIER_KEY = re.compile(r"(?:^|_)(?:id|sha256|md5|hash|revision|commit|digest|password)$")
NOT_BUSINESS = {"tfai_secret_sentinel": "credential canary of the secret scan, not business data"}
SIGN_IN_NAME = {"auth_user": ("/email", "/username")}


def table_rows(inst):
    """Every row of every table of the instance, as JSON (superuser: row level security does not hide rows)."""
    names = [r[0] for r in inst.sql("SELECT tablename FROM pg_tables WHERE schemaname = 'public' ORDER BY 1")]
    return {t: [r[0] for r in inst.sql(f'SELECT to_jsonb(x) FROM public."{t}" x')] for t in names}


def free_text(table, row):
    """The strings of a row the run scan reads: every one except the declared identifier, locator, digest and
    credential fields (see IDENTIFIER_KEY)."""
    if table in NOT_BUSINESS:
        return
    for path, text in strings(row):
        last = path.rsplit("/", 1)[-1].removesuffix("[]")
        if IDENTIFIER_KEY.search(last) or "/chain" in path:
            continue
        if path in SIGN_IN_NAME.get(table, ()):
            continue
        if table == "manifest.json" and path.startswith("/sources[]/bindings"):
            # [binding number, copy file id, copy digest, receipt id]: the backup's key-less copy of the
            # tfai_custody_binding identifier columns. A Drive file id is a locator that may hold a digit run.
            continue
        if table == "tfai_settings_version" and path == "/content/profile/F-013":  # BN9, declared (F-013)
            continue
        if table == "tfai_company_key" and row.get("kind") == "BN9" and path == "/value":  # its uniqueness key
            continue
        yield path, text


@pytest.mark.req("NFR-020")
def test_the_run_scan_skips_the_manifest_binding_locators_and_still_reads_free_text():
    """A synthetic Drive file id with an 8-digit run (seen in a whole-suite run at 8cb7a9d) is a locator, not text."""
    manifest = {"sources": [{"source_id": "s", "bindings": [[1, "SYNcpcdce163bc42a54086767", "0" * 64, "r"]]}],
                "note": "Transfer from 000123456789 paid"}
    found_paths = [path for path, _ in free_text("manifest.json", manifest)]
    assert not [p for p in found_paths if p.startswith("/sources[]/bindings")]
    assert [r for _, v in free_text("manifest.json", manifest) for r in kept_runs(v)] == ["000123456789"]
    assert [r for _, v in free_text("tfai_custody_binding", {"copy_file_id": "SYNcp54086767"}) for r in kept_runs(v)] == []


@pytest.mark.req("NFR-020")
def test_the_synthetic_short_code_never_forms_a_digit_run_and_the_scan_still_reads_the_field():
    """The seeded world's company short code (F-012) is random hex; all eight of its characters were digits once (the
    CI run of the push of 8972d55, S25537620), and the scan rightly read it as a kept number. The generator now puts a
    letter in the middle; the field itself stays in the scan."""
    codes = [short_code() for _ in range(2000)]
    assert all(re.fullmatch(r"S[0-9A-F]{4}X[0-9A-F]{4}", c) and re.fullmatch(r"[A-Z][A-Z0-9-]{1,11}", c) for c in codes)
    assert [r for c in codes for r in kept_runs(c)] == []
    row = {"content": {"profile": {"F-012": "S2553X7620", "F-010": "Note 25537620"}}}
    assert [r for _, v in free_text("tfai_settings_version", row) for r in kept_runs(v)] == ["25537620"]
    assert [r for _, v in free_text("tfai_settings_version", {"content": {"profile": {"F-012": "S25537620"}}})
            for r in kept_runs(v)] == ["25537620"]


@pytest.mark.req("NFR-020")
def test_the_run_scan_skips_the_sign_in_name_and_still_reads_free_text():
    """A synthetic e-mail whose random hex forms an 8-digit run (seen in the CI run at beb1908) is the account's sign-in
    name, not business text; other strings of the same row and the same address in another table are still read."""
    email = "owner-nfr20-8d7328-0392d3@synthetic.invalid"
    row = {"id": 2, "email": email, "username": email, "first_name": "Note 000123456789"}
    assert [r for _, v in free_text("auth_user", row) for r in kept_runs(v)] == ["000123456789"]
    assert [r for _, v in free_text("tfai_exception", {"note": email}) for r in kept_runs(v)] == ["7328-0392"]


# ---------------------------------------------------------------- NFR-020: last four digits and the ambiguity hold
@pytest.mark.req("NFR-020")
def test_two_accounts_ending_0042_are_kept_apart_and_an_ambiguous_statement_is_held(world):
    i, cid = world["i"], world["cid"]
    rows = i.sql("SELECT id, institution, masked_identifier FROM tfai_account WHERE company_id = %s ORDER BY institution",
                 [cid])
    assert [(str(r[0]), r[1], r[2]) for r in rows] == [(world["a"], "Synthetic Bank A", "****0042"),
                                                     (world["b"], "Synthetic Bank B", "****0042")]
    amb = world["ambiguous"]
    assert (amb["ok"], amb["code"], amb["field"]) == (False, "E-ACCOUNT-AMBIGUOUS", "account_last4")
    assert world["statements_after_hold"] == 0 and world["state1"] == world["state0"]  # held: nothing imported
    assert (world["unknown_last4"]["ok"], world["unknown_last4"]["code"]) == (False, "E-NOT-FOUND")
    bad = world["bad_last4"]
    assert (bad["code"], bad["rule"], bad["field"]) == ("E-FIELD-RULE", "F-064", "account_last4")
    got = {str(r[0]): str(r[1]) for r in i.sql("SELECT id, account_id FROM tfai_statement WHERE company_id = %s", [cid])}
    assert got == {world["st_a"]["statement_id"]: world["a"], world["st_b"]["statement_id"]: world["b"]}
    listed = i.ok(world["owner"], "account_list", company_id=cid)["accounts"]
    assert sorted(x["masked_identifier"] for x in listed) == ["****0042", "****0042"]
    assert len({x["account_id"] for x in listed}) == 2


@pytest.mark.req("NFR-020")
def test_free_text_is_masked_and_an_alias_or_reference_holding_a_number_is_refused(world):
    i, cid, banks = world["i"], world["cid"], world["banks"]
    ra = world["refused_alias"]
    assert (ra["ok"], ra["code"], ra["rule"]) == (False, "E-FIELD-RULE", "F-060") and "F-060" in ra["field"]
    rr = world["refused_reference"]
    assert (rr["ok"], rr["code"], rr["rule"]) == (False, "E-FIELD-RULE", "F-150")
    note = i.sql("SELECT content->'notes'->>'F-029' FROM tfai_settings_version WHERE company_id = %s", [cid])[0][0]
    assert note == f"Old account ****{banks[0][-4:]} closed in 2025"
    descs = [r[0] for r in i.sql("SELECT l.description FROM tfai_txn_line l JOIN tfai_statement s ON s.id = l.statement_id "
                                 "WHERE s.source_id = %s ORDER BY l.line_no", [world["src_a"]])]
    assert descs[0] == f"Transfer from ****{banks[0][-4:]}" and descs[2] == "Payment card ****1111"
    assert descs[5] == f"GST/HST {world['bn15']} supplier"  # the BN15 is kept as written
    assert descs[6] == f"Business number ****{world['bn9'][-4:]}"  # a bare BN9 in free text is masked
    exc = i.sql("SELECT evidence_refs->>'note', resolution_reason, resolution_evidence FROM tfai_exception WHERE id = %s",
                [world["exc"]["exception_id"]])[0]
    assert exc == (f"New account ****{banks[2][-4:]} asked by email", f"Verified account ****{banks[3][-4:]}",
                   f"Call log ****{banks[4][-4:]}")
    assert world["cpa"]["note"] == f"Fees debited from ****{banks[1][-4:]}"


@pytest.mark.req("NFR-020")
def test_exception_and_match_text_is_masked_by_the_tables_whatever_the_call_path(world):
    """Review WP01-REV-003: the masking of exception text no longer depends on a wrapper the caller goes through. The
    triggers of tfai_exception and tfai_manual_match mask it for every writer; the catalogue runs no renamed R0
    function, so the R0 functions the WP-01 wrappers call are not reachable as tools."""
    i, banks = world["i"], world["banks"]
    assert i.sql("SELECT count(*) FROM tfai_tool WHERE fn LIKE 'tfai\\_r0\\_%'")[0][0] == 0
    assert i.sql("SELECT count(*) FROM tfai_tool WHERE fn !~ '^tfai_tool_'")[0][0] == 0
    r0 = [r[0] for r in i.sql("SELECT proname FROM pg_proc WHERE proname ~ '^tfai_r0_' ORDER BY 1")]
    assert "tfai_r0_exception_raise" not in r0 and "tfai_r0_exception_resolve" not in r0
    assert "tfai_r0_statement_import" in r0  # same permission check and line masking as the wrapper (see the SQL)
    triggers = {r[0] for r in i.sql("SELECT tgname FROM pg_trigger WHERE NOT tgisinternal AND tgenabled = 'O'")}
    assert {"tfai_exception_mask", "tfai_manual_match_mask"} <= triggers
    num = world["exc_num"]
    assert num["ok"], num
    note = i.sql("SELECT evidence_refs->>'note' FROM tfai_exception WHERE id = %s", [num["exception_id"]])[0][0]
    assert note == f"****{banks[1][-4:]}"
    mm = i.sql("SELECT resolution_reason, resolution_evidence FROM tfai_manual_match WHERE id = %s",
               [world["match"]["match_id"]])[0]
    assert mm == (f"Agreed with account ****{banks[0][-4:]}", f"Letter ****{banks[1][-4:]}")
    ex = i.sql("SELECT resolution_reason, resolution_evidence FROM tfai_exception WHERE subject_id = %s",
               [world["match"]["match_id"]])
    assert ex == [(f"Agreed with account ****{banks[0][-4:]}", f"Letter ****{banks[1][-4:]}")]
    direct = i.sql("SELECT evidence_refs FROM tfai_exception WHERE id = %s", [world["direct"]])[0][0]
    assert direct == {"reason": "Seen ****4444", "rules": ["synthetic"]}


# ---------------------------------------------------------------- NFR-020 (a), (b), (c): the scan
@pytest.mark.req("NFR-020")
def test_no_seeded_number_in_tables_log_output_or_the_decrypted_backup_and_identifiers_are_kept(world):
    i, cid = world["i"], world["cid"]
    leaks, runs = [], []
    tables = table_rows(i)
    assert "tfai_txn_line" in tables and "tfai_audit_event" in tables and "tfai_exception" in tables
    for t, rows in tables.items():
        for row in rows:
            text = json.dumps(row, ensure_ascii=False)
            leaks += [(t, n, window(n, text)) for n in world["seeds"] if found(n, text)]
            runs += [(t, k, r, v[:80]) for k, v in free_text(t, row) for r in kept_runs(v)]
    members = world["backup"]
    assert "manifest.json" in members and "db/tfai_txn_line.jsonl" in members
    for name, body in members.items():
        lines = [json.loads(x) for x in body.splitlines() if x.strip()] if name.endswith(".jsonl") else [json.loads(body)]
        table = name[3:-6] if name.startswith("db/") else name
        text = "\n".join(json.dumps(row, ensure_ascii=False) for row in lines)
        leaks += [(name, n, window(n, text)) for n in world["seeds"] if found(n, text)]
        runs += [(name, k, r, v[:80]) for row in lines for k, v in free_text(table, row) for r in kept_runs(v)]
    output = "\n".join(world["out"])
    leaks += [("operator output", n, window(n, output)) for n in world["seeds"] if found(n, output)]
    assert leaks == [], "\n".join(map(repr, leaks[:12]))
    assert runs == [], "\n".join(map(repr, runs[:20]))
    # (c) retention: the declared identifier fields hold the exact values, in the database and in the backup
    content = i.sql("SELECT content FROM tfai_settings_version WHERE company_id = %s", [cid])[0][0]
    assert (content["profile"]["F-013"], content["tax"]["F-037"], content["tax"]["F-042"]) == (world["bn9"], "RT0001",
                                                                                            "RP0001")
    backed = [json.loads(x) for x in members["db/tfai_settings_version.jsonl"].splitlines() if x.strip()]
    assert [(r["content"]["profile"]["F-013"], r["content"]["tax"]["F-037"], r["content"]["tax"]["F-042"])
            for r in backed if r["company_id"] == cid] == [(world["bn9"], "RT0001", "RP0001")]
    lines = [json.loads(x) for x in members["db/tfai_txn_line.jsonl"].splitlines() if x.strip()]
    assert sum(f"GST/HST {world['bn15']} supplier" == r["description"] for r in lines) == 1
    # WP01-REV-001 closed (WP-03 D-7): every stored text was scanned above. The two statement CSV files are stored
    # masked (their text no longer hashes to the file); the text document, which masking does not change, is stored as
    # it is; the derived text of the PDF is masked
    basis = {str(r["id"]): (r["text_basis"], r["extracted_text_sha256"] == r["blob_sha256"])
             for r in tables["tfai_source_record"]}
    assert [basis[world[k]] for k in ("src_a", "src_b", "doc", "pdf")] == [
        ("ORIGINAL_MASKED", False), ("ORIGINAL_MASKED", False), ("ORIGINAL_MASKED", True), ("DERIVED_MASKED", False)]
    assert f"Please use account ****{world['banks'][4][-4:]} from now on" in [r["body"] for r in tables["tfai_source_text"]]
    assert sum(1 for x in members["db/tfai_source_text.jsonl"].splitlines() if x.strip()) == len(tables["tfai_source_text"])


@pytest.mark.req("NFR-020")
def test_the_server_log_holds_no_seeded_number(world):
    """K3 logs: a refused tool call is answered inside tfai_api_call and logs nothing; a statement that fails in the
    server is logged with its text and without its bound parameters (log_parameter_max_length_on_error = 0)."""
    if world["log"] is None or world["log0"] is None:
        pytest.skip("NOT_EXECUTED: TFAI_PG_LOG names no readable server log for this cluster")
    i, seed = world["i"], world["banks"][4]
    with psycopg.connect(i.app_dsn(), autocommit=True) as c:
        assert c.execute("SHOW log_parameter_max_length_on_error").fetchone()[0] == "0"
        with pytest.raises(psycopg.Error):
            c.execute("SELECT tfai_tool_statement_import(%s::jsonb)", [json.dumps({"account_last4": seed})])
    with open(world["log"], "rb") as fh:
        fh.seek(world["log0"])
        text = fh.read().decode("utf-8", "replace")
    assert "SELECT tfai_tool_statement_import($1::jsonb)" in text  # the failing statement was logged
    assert [(n, window(n, text)) for n in world["seeds"] if found(n, text)] == []
    assert kept_runs(text) == []


@pytest.mark.req("NFR-020")
def test_the_worker_logs_no_request_data():
    """K2 logs an error class name only: no request body, parameter or value is ever written to the Worker log."""
    calls = []
    for f in sorted((ROOT / "worker" / "src").glob("*.js")):
        calls += [(f.name, m.group(0)) for m in re.finditer(r"console\.[a-z]+\([^)]*\)", f.read_text(encoding="utf-8"))]
    assert calls == [("mcp.js", "console.error('mcp instructions not read', e && e.name)"), ("mcp.js", "console.error('mcp internal error', e && e.name)"),
                     ("system_ai.js", "console.error('the AI of the platform stopped', code)")]  # a code of the form E-..., never a text of the service
    assert "const code = /^E-[A-Z0-9-]{1,60}$/.test(x?.code ?? '') ? x.code : 'E-AI-FAILED';" in (ROOT / "worker" / "src" / "system_ai.js").read_text(encoding="utf-8")

