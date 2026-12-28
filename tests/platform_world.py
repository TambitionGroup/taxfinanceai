"""What the tests of step 6 share (tests/test_platform_*.py): an isolated synthetic instance of the edition PLATFORM with one own company of its
administrator, a CPA who holds two companies, and one user in each. The Worker tests get the sessions through TFAI_PLATFORM_FIXTURE
(worker/test/platform_tools.mjs). Every name, address and amount is made up."""
import json
import os
import uuid

from .b19_world import Inst
from .conftest import synth_email
from .test_editions import edition
from .test_r1c_clients import did, enter, use
from .test_rights import GMAIL, NAME, admin, by, me, sign_in
from .test_wp09a_backup import bk_login
from .test_worker import _uri


def platform(tmp_path_factory, label):
    tmp = tmp_path_factory.mktemp(f"platform-{label}")
    inst = Inst(label, tmp).install()
    pw = tmp / "first.pw"
    pw.write_text(uuid.uuid4().hex)
    inst.manage("tfai_bootstrap", "--email", synth_email(f"first-{label}"), "--password-file", str(pw))
    assert edition(inst, "PLATFORM")["edition"] == "PLATFORM"
    uid, email = inst.sql("SELECT id, email FROM auth_user")[0]
    w = {"inst": inst, "admin": {"id": uid, "email": email}, "s": {}}
    w["O1"] = did(admin(w, "company_create", legal_name="CO-RGA Synthetic", code="RGA"))["company_id"]
    did(by(w, "admin", "cpa_admit", gmail=GMAIL["ada"], name=NAME["ada"]))
    ada = sign_in(w, "ada")
    for k, n, u in (("K1", "RGK", "uma"), ("K2", "RGL", "uri")):
        w[k] = did(use(w, ada, "company_create", legal_name=f"CO-{n} Synthetic", code=n))["company_id"]
        did(by(w, "ada", "client_set", k, gmail=GMAIL[u], month_limit="744"))
        sign_in(w, u)
        inst.settle(me(w, "ada"), "profile_set", company_id=w[k], fiscal_year_end="12-31", fiscal_period_start="2026-01-01", functional_currency="CAD")
    r, first = enter(w, inst.web_subject(w["admin"]), "")
    did(r)
    b = json.loads(first["binding"])
    fixture = {"dsn": _uri(inst.app_dsn()), "backup": _uri(bk_login(inst)), "admin": first["raw"], **{n: w["s"][n]["raw"] for n in ("ada", "uma", "uri")},
               "o1": w["O1"], "k1": w["K1"], "k2": w["K2"], "ada_id": me(w, "ada")["id"], "uma_sub": "google-rights-uma", "uma_mail": GMAIL["uma"],
               "binding": {**b, "schema_head": b["schema_head_min"]}}
    return {**w, "env": dict(os.environ, TFAI_PLATFORM_FIXTURE=json.dumps(fixture))}
