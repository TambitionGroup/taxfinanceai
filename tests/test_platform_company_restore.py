"""Step 6 (R-222): one of three companies is restored alone from a backup set into the installation that made it. Its rows are those of the set again, the
other two are unchanged row by row, and nothing is written without --confirm. A synthetic installation with three companies makes one set through the local
K4 stand-in (as in tests/test_wp09a_recover.py). Synthetic data only."""
import uuid

import pytest

from operations.bk_local_agent import Agent, LocalDrive
from .b19_world import Books, Inst
from .conftest import synth_email
from .test_wp09a_backup import Key, binding_of, bk_login, out_json, register_agent
from .test_wp09a_recover import LINE_ENDS, recover_cli, refused

BACK_TO_REVIEW = {"tfai_proposal", "tfai_confirmation", "tfai_validity_event"}  # an approval of the set is not one of today


def state(w, cid):
    """The rows of a company in the tables that a restore replaces, as counts and hashes."""
    got = w["src"].sql("SELECT tfai_bk.company_digest(%s) -> 'tables'", [cid])[0][0]
    keeps = {r[0] for r in w["src"].sql("SELECT t FROM unnest(%s::text[]) t WHERE tfai_bk.company_restore_keeps(t)", [list(got)])}
    return {t: (v["rows"], v["sha256"]) for t, v in got.items() if t not in keeps}


def whole(w, cid):
    return w["src"].sql("SELECT tfai_bk.company_digest(%s) ->> 'digest_sha256'", [cid])[0][0]


def run(w, book, *more):
    return recover_cli(w["src"], "restore-company", "--folder", w["root"], "--set", w["sid"], "--key-file", w["key"].secret, "--company", w[book].cid, *more, target=w["src"])


def outline(w):
    """What the restore takes away for its transaction and must leave as it was."""
    return w["src"].sql("""SELECT (SELECT tfai_bk.schema_fingerprint() ->> 'schema_sha256'),
        (SELECT count(*) FROM pg_constraint WHERE connamespace = 'public'::regnamespace AND contype = 'f' AND convalidated),
        (SELECT count(*) FROM pg_trigger t JOIN pg_class c ON c.oid = t.tgrelid WHERE c.relnamespace = 'public'::regnamespace AND NOT t.tgisinternal AND t.tgenabled = 'O'),
        (SELECT count(*) FROM pg_class WHERE relnamespace = 'public'::regnamespace AND relforcerowsecurity)""")[0]


@pytest.fixture(scope="module")
def cw(tmp_path_factory, bootstrapped):
    tmp = tmp_path_factory.mktemp("company-restore")
    src = Inst("cr", tmp).install()
    pw = tmp / "first.pw"
    pw.write_text(uuid.uuid4().hex)
    src.manage("tfai_bootstrap", "--email", synth_email("first-cr"), "--password-file", str(pw))
    books = {n: Books(src, n) for n in ("CRA", "CRB", "CRC")}
    approved = books["CRA"].approved()
    for n, b in books.items():
        src.register(b.owner, b.cid, f"Synthetic note of {n}\n".encode(), f"{n}-note.txt")
        src.ok(b.owner, "requirement_add", company_id=b.cid, words=LINE_ENDS, understanding="Synthetic understanding", effect="AT_ONCE")
    key = Key(tmp / "gnupg")
    src.manage("tfai_bk", "key-register", "--public-key", str(key.public))
    root = tmp / "drive"
    res = Agent(bk_login(src), register_agent(src, "k4-company"), root, binding_of(src), batch=5).run_cycle()
    assert res["outcome"] == "MATERIALIZED"
    w = {"src": src, "key": key, "root": root, "sid": res["set_id"], "approved": approved["proposal_id"], **books}
    assert LocalDrive(root).folder(w["sid"]).is_dir()
    w["then"] = {n: state(w, b.cid) for n, b in books.items()}
    # what happens after the set: in the company to be restored, and in another one
    for n in ("CRA", "CRB"):
        src.register(books[n].owner, books[n].cid, f"Synthetic later note of {n}\n".encode(), f"{n}-later.txt")
    yield w
    key.close()


def test_what_no_set_holds_is_not_given_up_silently(cw):
    now = {n: whole(cw, cw[n].cid) for n in ("CRA", "CRB", "CRC")}
    assert refused(run(cw, "CRA", "--confirm", cw["CRA"].cid)).startswith("E-RECOVER-UNSAVED: ")
    assert refused(run(cw, "CRA", "--unsaved", "--confirm", cw["CRB"].cid)).startswith("E-RECOVER-CONFIRM")
    assert refused(recover_cli(cw["src"], "restore-company", "--folder", cw["root"], "--set", cw["sid"], "--key-file", cw["key"].secret, "--company",
                               str(uuid.uuid4()), "--unsaved", target=cw["src"])).startswith("E-BK-COMPANY")
    assert {n: whole(cw, cw[n].cid) for n in now} == now


def test_the_rehearsal_reports_everything_and_changes_nothing(cw):
    now, form = {n: whole(cw, cw[n].cid) for n in ("CRA", "CRB", "CRC")}, outline(cw)
    res = run(cw, "CRA", "--unsaved")
    assert res.returncode == 0 and res.stdout.startswith("COMPANY_RESTORE_REHEARSED"), res.stdout + res.stderr
    got = out_json(res)
    assert (got["executed"], got["others_unchanged"], got["documents_after_the_set"], got["approvals_back_to_review"]) == (False, True, 1, [cw["approved"]])
    assert got["newer_than_the_newest_set"] > 0
    assert {n: whole(cw, cw[n].cid) for n in now} == now and outline(cw) == form
    assert not cw["src"].sql("SELECT 1 FROM tfai_audit_event WHERE action = 'COMPANY_RESTORED'")


def test_one_company_has_the_state_of_the_set_and_the_others_are_unchanged(cw):
    src, a = cw["src"], cw["CRA"].cid
    now, form = {n: whole(cw, cw[n].cid) for n in ("CRB", "CRC")}, outline(cw)
    logged = src.sql("SELECT count(*) FROM tfai_audit_event WHERE company_id = %s", [a])[0][0]
    res = run(cw, "CRA", "--unsaved", "--confirm", a)
    assert res.returncode == 0 and res.stdout.startswith("COMPANY_RESTORED"), res.stdout + res.stderr
    assert out_json(res)["executed"] is True
    got = state(cw, a)
    assert {t: v for t, v in got.items() if t not in BACK_TO_REVIEW} == {t: v for t, v in cw["then"]["CRA"].items() if t not in BACK_TO_REVIEW}
    assert {n: whole(cw, cw[n].cid) for n in now} == now and outline(cw) == form
    assert src.sql("SELECT words FROM tfai_requirement WHERE company_id = %s", [a]) == [(LINE_ENDS,)]
    # the later document is gone, the log of the time after the set is not, and the restore itself stands there
    assert not src.sql("SELECT 1 FROM tfai_source_record WHERE company_id = %s AND original_filename = 'CRA-later.txt'", [a])
    assert src.sql("SELECT count(*) FROM tfai_audit_event WHERE company_id = %s", [a])[0][0] > logged
    assert src.sql("SELECT actor_kind FROM tfai_audit_event WHERE company_id = %s AND action = 'COMPANY_RESTORED'", [a]) == [("OPERATOR",)]
    # an approval of that day waits for a person again
    assert src.sql("SELECT status FROM tfai_proposal WHERE id = %s", [cw["approved"]]) == [("PENDING_APPROVAL",)]
    # the installation goes on: new documents in the restored company and in another one
    for n in ("CRA", "CRB"):
        src.register(cw[n].owner, cw[n].cid, f"Synthetic next note of {n}\n".encode(), f"{n}-next.txt")


def test_a_company_whose_rows_are_gone_comes_back_with_the_access_of_the_set(cw):
    src, c = cw["src"], cw["CRC"].cid
    now = {n: whole(cw, cw[n].cid) for n in ("CRA", "CRB")}
    people = {r[0] for r in src.sql("SELECT u.email FROM tfai_membership m JOIN auth_user u ON u.id = m.user_id WHERE m.company_id = %s AND m.revoked_at IS NULL", [c])}
    assert people
    src.sql("""DO $x$ DECLARE r record; BEGIN
        PERFORM set_config('session_replication_role', 'replica', true);
        FOR r IN SELECT k.relname FROM pg_class k JOIN pg_attribute a ON a.attrelid = k.oid AND a.attname = 'company_id' AND NOT a.attisdropped
                  WHERE k.relnamespace = 'public'::regnamespace AND k.relkind = 'r' LOOP
          EXECUTE format('DELETE FROM public.%I WHERE company_id = ''""" + c + """''', r.relname);
        END LOOP;
        UPDATE public.tfai_company SET workspace_state = 'DELETED' WHERE id = '""" + c + """'; END $x$""")
    res = run(cw, "CRC", "--unsaved", "--confirm", c)
    assert res.returncode == 0, res.stdout + res.stderr
    got = out_json(res)
    assert got["was"] == "DELETED" and set(got["people_with_access"]) == people
    assert state(cw, c) == cw["then"]["CRC"]
    assert {n: whole(cw, cw[n].cid) for n in now} == now
    src.register(cw["CRC"].owner, c, b"Synthetic note after the return\n", "CRC-back.txt")
