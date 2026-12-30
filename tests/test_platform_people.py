"""Step 6 (OD-170, OD-172, OD-173, OD-181, OD-182; R-019 to R-022, R-053 to R-058, R-137, R-140 to R-142, R-151, R-168, R-219 to R-221, R-231, R-239, R-240):
what people do on the platform, end to end.

Runs worker/test/platform_people.test.mjs: the Worker unchanged in Node against an isolated synthetic instance of the edition PLATFORM. Then checks in the
database that nothing was deleted when a user left, who holds the company after the change of the CPA, and that a visitor who was turned away left nothing.
Synthetic data only."""
import os
import uuid

import pytest

from .b19_world import Inst
from .conftest import synth_email
from .platform_world import platform
from .test_pages import _functions, _head
from .test_rights import me
from .test_worker import run_node

NODE_TESTS = 13
PART_TESTS = 16


@pytest.fixture(scope="module")
def pw(tmp_path_factory, bootstrapped):
    w = platform(tmp_path_factory, "ppl")
    inst, ada = w["inst"], me(w, "ada")
    inst.settle(ada, "account_register", company_id=w["K1"], kind="BANK", currency="CAD", institution="Synthetic Bank", display_name="Chequing", identifier="4321")
    inst.ok(ada, "output_request", company_id=w["K1"], report="MISSING_DOCUMENTS", fiscal_year=2026)
    return w


def test_people_on_the_platform_through_the_web(pw):
    out = run_node(pw["env"], "test/platform_people.test.mjs")
    assert "ℹ fail 0" in out and "ℹ cancelled 0" in out and f"ℹ pass {NODE_TESTS}" in out, out[-9000:]
    inst = pw["inst"]
    # the user of K2 left: the access is over, and every file and message is still there
    assert inst.sql("SELECT state FROM tfai_client WHERE company_id = %s", [pw["K2"]]) == [("DISABLED",)]
    assert inst.sql("SELECT count(*) FROM tfai_store_file WHERE company_id = %s AND role = 'INBOX' AND state = 'READY'", [pw["K2"]]) == [(3,)]
    assert inst.sql("SELECT count(*) FROM tfai_audit_event WHERE company_id = %s AND action = 'CLIENT_LEFT'", [pw["K2"]]) == [(1,)]
    # the new CPA holds K1, the first one has no access to it any more, and K2 stays with the first one
    holder = {k: inst.sql("SELECT tfai_holder(%s)", [pw[k]])[0][0] for k in ("K1", "K2")}
    assert holder["K2"] == me(pw, "ada")["id"] != holder["K1"]
    assert not inst.sql("SELECT 1 FROM tfai_membership WHERE company_id = %s AND user_id = %s AND status = 'ACTIVE'", [pw["K1"], me(pw, "ada")["id"]])
    # one person registered; of the others there is neither an account nor an address
    assert inst.sql("SELECT count(*) FROM tfai_account_self") == [(1,)] and inst.sql("SELECT count(*) FROM tfai_terms_acceptance") == [(1,)]
    assert "self.three" not in str(inst.sql("SELECT row_to_json(r)::text FROM tfai_registration r")) + str(inst.sql("SELECT email FROM auth_user"))
    # what the people wrote is not in the log
    said = str(inst.sql("SELECT detail::text FROM tfai_audit_event")) + str(inst.sql("SELECT row_to_json(l)::text FROM tfai_event_log l"))
    assert "Synthetic question" not in said and "none are missing" not in said


def test_the_parts_of_the_platform_that_need_no_database():
    """Archive, search, letters and the text of Excel and Word files (worker/test/platform_parts.test.mjs)."""
    out = run_node(dict(os.environ), "test/platform_parts.test.mjs")
    assert "ℹ fail 0" in out and "ℹ cancelled 0" in out and f"ℹ pass {PART_TESTS}" in out, out[-9000:]


def test_the_migration_goes_back_and_forward(pw, tmp_path_factory):
    """An installation without anything of the platform goes back and forward; one that holds something is refused and keeps it."""
    tmp = tmp_path_factory.mktemp("platform-back")
    inst = Inst("bak", tmp).install()
    pw_file = tmp / "first.pw"
    pw_file.write_text(uuid.uuid4().hex)
    inst.manage("tfai_bootstrap", "--email", synth_email("first-bak"), "--password-file", str(pw_file))
    tools = "SELECT md5(string_agg(t::text, '|' ORDER BY name)) FROM tfai_tool t"
    here, now = (_functions(inst), inst.sql(tools)), _head(inst)
    before = inst.sql("SELECT name FROM django_migrations WHERE app = 'banking' ORDER BY id DESC LIMIT 2")
    inst.manage("migrate", "--database", "operator", "banking", before[1][0])
    assert _head(inst) == now - 1
    assert inst.sql("SELECT to_regclass('public.tfai_store_file') IS NULL, to_regclass('public.tfai_message') IS NULL, to_regclass('public.tfai_ai_call') IS NULL") == [(True, True, True)]
    inst.manage("migrate", "--database", "operator")
    assert _head(inst) == now and (_functions(inst), inst.sql(tools)) == here
    used = pw["inst"]
    files = used.sql("SELECT count(*) FROM tfai_store_file")
    res = used.manage("migrate", "--database", "operator", "banking", before[1][0], check=False)
    assert res.returncode != 0 and "E-STORE-HISTORY" in res.stderr and used.sql("SELECT count(*) FROM tfai_store_file") == files and _head(used) == now
