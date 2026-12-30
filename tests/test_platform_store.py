"""Step 6 (OD-168 to OD-172; R-212 to R-214, R-221, R-222, R-224): the storage of the platform, end to end.

Runs worker/test/platform.test.mjs: the Worker unchanged in Node against an isolated synthetic instance of the edition PLATFORM with one own
company, a CPA who holds two companies, and one user in each; Google is worker/test/fake_google.mjs. Then checks what is in the
database: no permission in clear text, the log, and the separation of the companies. Synthetic data only."""
import subprocess
import sys
from pathlib import Path

import pytest

from .platform_world import platform
from .test_rights import me
from .test_worker import run_node

ROOT = Path(__file__).resolve().parent.parent
NODE_TESTS = 16


@pytest.fixture(scope="module")
def sw(tmp_path_factory, bootstrapped):
    return platform(tmp_path_factory, "sto")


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
