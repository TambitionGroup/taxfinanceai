"""TFAI-DEC-NEXT-002, step 3 of the next version, K3: who may delete a company, asked again when the deletion runs (schema head 66; TFAI-NVR-002 OD-164,
OD-167; R-016, R-017, R-018, R-164, R-200, R-201; criteria 4.22 to 4.25). The right belongs to the present holder. An owner names the next holder, asks for
the deletion of the company and sees the preview; while they confirm, the other person takes the company over: nothing is deleted, the old request is void,
and the former holder is refused by the page, with the old preview and by the function itself. A CPA then deletes a company of theirs: refused with an
old sign-in, a suspended account and another name, carried out within the fifteen minutes, with a record that stays. The backup, the trial restore and
the executor are the real ones (tests/test_wp09a_reset_execute.py). A change of the data after the backup is tested in
tests/test_wp09a_reset.py::test_data_changed_after_the_snapshot_ends_the_request_stale. Synthetic data only."""
import json
import uuid
from types import SimpleNamespace

import psycopg
import pytest

from operations.bk_local_agent import Agent
from .b19_world import BANK_MAP, Books, Inst
from .conftest import synth_email
from .test_editions import admin, edition
from .test_r1c_clients import did, enter, use
from .test_rights import ask, denied
from .test_wp09a_backup import Key, binding_of, bk_login, register_agent
from .test_wp09a_reset import Bg, Web, row, steps, wait_for_lock, write_ok
from .test_wp09a_reset_execute import audit_max, company, confirm, counts, diff, digest, preview, verified

NEXT, CPA, USER = "nia.rights@gmail.com", "ada.delete@gmail.com", "uma.delete@gmail.com"


class CpaWeb:
    """The web app of a CPA: signed in by the address the administrator admitted."""

    def __init__(self, w, sub, gmail):
        self.w, self.sub, self.gmail, self.s = w, sub, gmail, None

    def signin(self, age_minutes=0):
        r, self.s = enter(self.w, self.sub, self.gmail)
        did(r)
        if age_minutes:
            self.w["inst"].sql("UPDATE tfai_web_session SET created_at = created_at - make_interval(mins => %s) WHERE token_sha256 = %s", [age_minutes, self.s["token"]])
        return self

    def call(self, tool, conn=None, **inp):
        assert conn is None
        return use(self.w, self.s, tool, **inp)


@pytest.fixture(scope="module")
def dw(tmp_path_factory, bootstrapped):
    tmp = tmp_path_factory.mktemp("rights-delete")
    src = Inst("rgd", tmp).install()
    pw = tmp / "first.pw"
    pw.write_text(uuid.uuid4().hex)
    src.manage("tfai_bootstrap", "--email", synth_email("first-rgd"), "--password-file", str(pw))
    assert edition(src, "PLATFORM")["edition"] == "PLATFORM"
    uid, email = src.sql("SELECT id, email FROM auth_user")[0]
    w = {"inst": src, "src": src, "tmp": tmp, "admin": {"id": uid, "email": email}}
    # an own company with a statement and an approved entry, another one beside it, and the person who will take the first one over
    books = {n: Books(src, n) for n in ("RDA", "RDB")}
    books["RDA"].approved()
    w["next"] = src.user("next-rgd")
    src.sql("UPDATE auth_user SET email = %s WHERE id = %s", [NEXT, w["next"]["id"]])
    # a CPA who joined the platform, with one company of a user
    did(admin(w, "cpa_admit", gmail=CPA, name="Ada Example"))
    ada = CpaWeb(w, "google-delete-ada", CPA).signin()
    k1 = did(ada.call("company_create", legal_name="CO-RDK Synthetic", code="RDK"))["company_id"]
    did(ada.call("client_set", company_id=k1, gmail=USER))
    w["ada"] = {"id": src.sql("SELECT user_id FROM tfai_cpa_account")[0][0]}
    src.settle(w["ada"], "profile_set", company_id=k1, fiscal_year_end="12-31", fiscal_period_start="2026-01-01", functional_currency="CAD")
    src.ok(w["ada"], "mapping_create", company_id=k1, kind="STATEMENT", spec=BANK_MAP)
    src.register(w["ada"], k1, b"A synthetic note of the user\n", "note.txt")
    books["RDK"] = SimpleNamespace(cid=k1, owner=w["ada"])
    w["books"], w["web"] = books, {"RDA": Web(src, books["RDA"].owner), "RDK": ada, "next": Web(src, w["next"])}
    w["key"] = Key(tmp / "gnupg")
    src.manage("tfai_bk", "key-register", "--public-key", str(w["key"].public))
    w["root"] = tmp / "drive"
    w["agent"] = Agent(bk_login(src), register_agent(src, "k4-rights"), w["root"], binding_of(src), batch=50)
    assert w["agent"].run_cycle()["outcome"] == "MATERIALIZED"
    yield w
    src.sql("DELETE FROM tfai_clock_override")
    w["key"].close()


# 4.22, 4.23 (R-016, R-017, R-164)
def test_a_deletion_that_is_being_confirmed_does_not_run_after_somebody_else_took_the_company_over(dw):
    w, src, a, web = dw, dw["src"], dw["books"]["RDA"], dw["web"]["RDA"]
    offer = did(web.signin().call("holder_offer", company_id=a.cid, gmail=NEXT))
    assert offer["name"] == w["next"]["email"]
    assert web.call("holder_offer", company_id=a.cid, gmail=NEXT)["code"] == "E-HOLDER-OFFER-OPEN"
    rid, sid = verified(w, "RDA", "DELETE", "rgdt1")
    p = preview(w, "RDA", rid)
    held = {t: n for t, n in counts(w, a.cid).items() if t not in ("tfai_audit_event", "tfai_membership", "tfai_company_holder")}
    listed = did(w["web"]["next"].signin().call("holder_offer_list"))["offers"]
    assert [(o["offer_id"], o["legal_name"], o["to_you"]) for o in listed] == [(offer["offer_id"], "CO-RDA Synthetic", True)]
    # the other person has taken over, but the step is not finished yet; the confirmation of the deletion comes in and waits for it
    with psycopg.connect(src.app_dsn()) as conn:
        t = did(w["web"]["next"].call("holder_accept", conn=conn, offer_id=offer["offer_id"]))
        assert (t["company_id"], t["holder"], t["role"]) == (a.cid, True, "OWNER")
        bg = Bg(lambda: confirm(w, "RDA", rid, p))
        bg.start()
        wait_for_lock(w)
        conn.commit()
    bg.join(30)
    assert bg.exc is None and (bg.res["ok"], bg.res["code"]) == (False, "E-HOLDER-ONLY"), (bg.exc, bg.res)
    # the old request is void and says why
    q = row(w, rid)
    assert (q["state"], q["detail"]["code"], q["executed_xid"]) == ("CANCELLED", "E-RESET-HOLDER-CHANGED", None) and q["closed_at"]
    assert "CONFIRMED" not in steps(w, rid) and src.sql("SELECT detail ->> 'code' FROM tfai_audit_event WHERE company_id = %s AND action = 'RESET_ABORTED'", [a.cid]) == [("E-RESET-HOLDER-CHANGED",)]
    # the former holder asks for a new deletion, confirms the old preview and calls the functions behind the page: refused each time, and each time in the log
    uid = a.owner["id"]
    body = {"request_id": rid, "set_id": p["preview"]["set_id"], "preview_sha256": p["preview_sha256"], "typed_name": p["preview"]["legal_name"], "confirm": True}
    assert web.signin().call("reset_request", company_id=a.cid, action="DELETE", scope="COMPANY")["code"] == "E-HOLDER-ONLY"
    assert confirm(w, "RDA", rid, p)["code"] == "E-HOLDER-ONLY"
    assert ask(w, uid, a.cid, "SELECT tfai_reset_confirm_do(%s::jsonb)", json.dumps(body)) == "E-HOLDER-ONLY"
    assert ask(w, uid, a.cid, "SELECT tfai_reset_open('DELETE', 'COMPANY')") == "E-HOLDER-ONLY"
    assert denied(w, "DENY_RESET", uid, a.cid) == ["E-HOLDER-ONLY"] * 5
    # nor does the new holder carry out what the former one had asked for
    assert w["web"]["next"].signin().call("reset_confirm", company_id=a.cid, **body)["code"] == "E-RESET-CLOSED"
    # all data are there, the company takes work again, and the former holder is still its owner without this right
    assert {t: n for t, n in counts(w, a.cid).items() if t in held} == {**held, "tfai_holder_offer": 1}
    assert company(w, "RDA")[0] == "ACTIVE" and write_ok(w, "RDA")["ok"] is True
    seen = lambda x: next((c["role"], c["holder"]) for c in did(x.call("company_list"))["companies"] if c["company_id"] == a.cid)  # noqa: E731
    assert (seen(web), seen(w["web"]["next"])) == (("OWNER", False), ("OWNER", True))
    h = did(w["web"]["next"].call("person_list", company_id=a.cid))["holders"]
    assert [(x["name"], "until" in x, x.get("named_by")) for x in h] == [(a.owner["email"], True, None), (w["next"]["email"], False, a.owner["email"])]
    w["set"] = sid


# 4.24, 4.25 (R-018, R-200, R-201)
def test_a_cpa_deletes_a_company_of_theirs_once_every_condition_holds(dw):
    w, src, k, web = dw, dw["src"], dw["books"]["RDK"], dw["web"]["RDK"]
    m0 = audit_max(w)
    others = {n: digest(w, n, m0) for n in ("RDA", "RDB")}
    rid, _ = verified(w, "RDK", "DELETE", "rgdt2")
    p = preview(w, "RDK", rid)
    # four times no, each with a reason of its own; nothing changes and the request stays open
    held = counts(w, k.cid)
    web.signin(age_minutes=10)
    assert confirm(w, "RDK", rid, p)["code"] == "E-SIGNIN-RECENT"
    web.signin()
    uid = w["ada"]["id"]
    did(admin(w, "account_suspend", user_id=uid, suspended=True, reason="Synthetic reason"))
    assert confirm(w, "RDK", rid, p)["code"] == "E-ACCOUNT-SUSPENDED"
    assert ask(w, uid, k.cid, "SELECT tfai_reset_confirm_do(%s::jsonb)", json.dumps({"request_id": rid})) == "E-ACCOUNT-SUSPENDED"
    did(admin(w, "account_suspend", user_id=uid, suspended=False, reason="Synthetic reason ended"))
    assert confirm(w, "RDK", rid, p, typed="CO-RDA Synthetic")["code"] == "E-RESET-NAME-MISMATCH"
    assert confirm(w, "RDK", rid, p, typed="RDK")["code"] == "E-RESET-NAME-MISMATCH"  # the short code is not enough
    assert row(w, rid)["state"] == "VERIFIED" and {t: n for t, n in counts(w, k.cid).items() if t != "tfai_audit_event"} == {t: n for t, n in held.items() if t != "tfai_audit_event"}
    # now with everything in order
    r = confirm(w, "RDK", rid, p)
    assert (r["ok"], r["outcome"], r["action"], r["company_state"]) == (True, "CONFIRMED", "DELETE", "DELETED"), r
    assert {t for t, n in counts(w, k.cid).items() if n} == {"tfai_audit_event"}
    # the record that stays: who, when, on which backup, and what was cleared
    q = row(w, rid)
    assert (q["user_id"], q["legal_name"], q["action"], q["state"]) == (uid, "CO-RDK Synthetic", "DELETE", "CONFIRMED") and q["set_id"] == p["preview"]["set_id"] and q["closed_at"]
    assert steps(w, rid) == ["REQUESTED", "BACKED_UP", "VERIFIED", "PREVIEWED", "CONFIRMED"]
    d = src.sql("SELECT detail FROM tfai_reset_log WHERE request_id = %s AND step = 'CONFIRMED'", [rid])[0][0]
    assert d["company_state"] == "DELETED" and d["cleared_rows"]["tfai_source_record"] >= 1 and d["cleared_rows"]["tfai_company_holder"] == 1
    # the company is gone for the CPA and for the user, and no other company changed
    assert k.cid not in json.dumps(did(web.call("company_list"))) and web.call("todo_list", company_id=k.cid)["code"] == "E-NOT-FOUND"
    assert enter(w, "google-delete-uma", USER)[0].get("ok") is not True
    assert all(diff(w, others[n], digest(w, n, m0)) == [] for n in others)
