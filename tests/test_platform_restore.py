"""Step 6 (R-222): the files of the platform after a restore. Runs worker/test/platform_restore.test.mjs against an instance that is left as
tfai_recover leaves one (LOST), and then releases the companies with the Operator command. Synthetic data only."""
import json
import uuid

import pytest

from .platform_world import platform
from .test_wp09a_backup import out_json
from .test_wp09a_recover import target_url
from .test_worker import _uri, run_node

NODE_TESTS = 3
SET = str(uuid.uuid4())
# what a restore leaves (operations/sql/wp09a_restore.sql, restore_finish); the accounts of Google are credentials and are in no set
LOST = [
    f"UPDATE tfai_instance SET mode = 'RESTORED_QUARANTINE', backup_id = '{SET}', restored_at = clock_timestamp() WHERE id = 1",
    "INSERT INTO tfai_company_quarantine (company_id, backup_id, backup_created_at, restored_at, state) "
    f"SELECT id, '{SET}', clock_timestamp(), clock_timestamp(), 'QUARANTINED' FROM tfai_company",
    "UPDATE tfai_agent SET status = 'REVOKED', revoked_at = clock_timestamp() WHERE status = 'ACTIVE'",
    "DELETE FROM tfai_platform_drive",
    "UPDATE tfai_store_file SET tried_at = NULL",  # the set was made hours before
]


@pytest.fixture(scope="module")
def rs(tmp_path_factory, bootstrapped):
    w = platform(tmp_path_factory, "prs")
    fx = json.loads(w["env"]["TFAI_PLATFORM_FIXTURE"])
    w["env"]["TFAI_PLATFORM_FIXTURE"] = json.dumps({**fx, "operator": _uri(w["inst"].super_url()), "lost": LOST})
    out = run_node(w["env"], "test/platform_restore.test.mjs")
    assert "ℹ fail 0" in out and "ℹ cancelled 0" in out and f"ℹ pass {NODE_TESTS}" in out, out[-9000:]
    return w


def test_the_result_is_kept_as_the_sweep_of_each_company_and_no_record_is_lost(rs):
    inst = rs["inst"]
    got = dict(inst.sql("SELECT company_id::text, bool_and(complete) FROM tfai_sweep_run WHERE mode = 'RESTORE' GROUP BY 1"))
    assert got[rs["K1"]] and got[rs["K2"]] and rs["O1"] not in got  # the company with its own Drive is checked by its agent
    assert inst.sql("SELECT count(*), count(missing_at) FROM tfai_store_file WHERE state = 'READY'")[0] == (5, 1)


def test_the_operator_releases_what_was_looked_at_and_the_rest_says_why_not(rs):
    inst = rs["inst"]
    res = inst.manage("tfai_recovery_run", "companies", "--release", check=False, TFAI_RECOVER_TARGET_URL=target_url(inst))
    got = {x["company_id"]: (x["released"], x["why"]) for x in out_json(res)["release"]}
    assert got == {rs["K1"]: (True, None), rs["K2"]: (True, None), rs["O1"]: (False, "FILES_NOT_LOOKED_AT")}, res.stdout + res.stderr
    assert set(inst.sql("SELECT company_id::text, state, released_at IS NOT NULL, released_by FROM tfai_company_quarantine")) == {
        (rs["K1"], "RELEASED", True, None), (rs["K2"], "RELEASED", True, None), (rs["O1"], "QUARANTINED", False, None)}
    assert inst.sql("SELECT mode FROM tfai_instance WHERE id = 1")[0][0] == "RESTORED_QUARANTINE"  # until the last company is released
    log = inst.sql("SELECT count(*) FROM tfai_audit_event WHERE action = 'COMPANY_RELEASED' AND actor_kind = 'OPERATOR'")
    assert log[0][0] == 2
    # a second call finds nothing more to release
    res = inst.manage("tfai_recovery_run", "companies", "--release", check=False, TFAI_RECOVER_TARGET_URL=target_url(inst))
    assert [x["company_id"] for x in out_json(res)["release"]] == [rs["O1"]]
