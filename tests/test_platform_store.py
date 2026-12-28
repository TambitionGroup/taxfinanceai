"""Step 6 (OD-168 to OD-172; R-212 to R-214, R-221, R-222, R-224): the storage of the platform, end to end.

Runs worker/test/platform.test.mjs: the Worker unchanged in Node against an isolated synthetic instance of the edition PLATFORM with one own
company, a CPA who holds two companies, and one user in each; Google is worker/test/fake_google.mjs. Then checks what is in the
database: no permission in clear text, the log, and the separation of the companies. Synthetic data only."""
import json
import os
import subprocess
import sys
import uuid
from pathlib import Path

import pytest

from .b19_world import Inst
from .conftest import synth_email
from .test_editions import edition
from .test_r1c_clients import did, enter, use
from .test_rights import GMAIL, NAME, admin, by, me, sign_in
from .test_wp09a_backup import bk_login
from .test_worker import _uri, run_node

ROOT = Path(__file__).resolve().parent.parent
NODE_TESTS = 10


@pytest.fixture(scope="module")
def sw(tmp_path_factory, bootstrapped):
    tmp = tmp_path_factory.mktemp("store")
    inst = Inst("sto", tmp).install()
    pw = tmp / "first.pw"
    pw.write_text(uuid.uuid4().hex)
    inst.manage("tfai_bootstrap", "--email", synth_email("first-sto"), "--password-file", str(pw))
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


def test_the_storage_of_the_platform_through_the_web(sw):
    out = run_node(sw["env"], "test/platform.test.mjs")
    assert "ℹ fail 0" in out and "ℹ cancelled 0" in out and f"ℹ pass {NODE_TESTS}" in out, out[-9000:]
    inst = sw["inst"]
    # the permission of an account is only there encrypted, and an account only as a fingerprint
    kept = str(inst.sql("SELECT row_to_json(d)::text FROM tfai_platform_drive d"))
    assert "refresh-" not in kept and "@gmail.com" not in kept
    # who uploaded is named, and no file stands in a company it was not sent to
    assert set(inst.sql("SELECT DISTINCT company_id::text, made_by_id FROM tfai_store_file WHERE role = 'INBOX' AND state = 'READY'")) == {
        (sw["K1"], me(sw, "uma")["id"]), (sw["K1"], me(sw, "ada")["id"]), (sw["K2"], me(sw, "uri")["id"])}
    assert not inst.sql("SELECT 1 FROM tfai_store_file WHERE company_id = %s", [sw["O1"]])
    # neither the log of the companies nor the faults name an address of Google or a permission
    said = str(inst.sql("SELECT detail::text FROM tfai_audit_event")) + str(inst.sql("SELECT row_to_json(l)::text FROM tfai_event_log l"))
    assert "googleapis" not in said and "refresh-" not in said and "access-" not in said


def test_the_worker_reads_and_writes_files_as_the_agent_does():
    """worker/src/k4_port.js is made from the sources of the agent; a difference means that one of the two was changed alone."""
    r = subprocess.run([sys.executable, str(ROOT / "tools" / "k4_port.py"), "--check"], capture_output=True, text=True, check=False)
    assert r.returncode == 0, r.stdout + r.stderr
