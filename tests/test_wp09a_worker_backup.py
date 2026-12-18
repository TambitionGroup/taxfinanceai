"""WP-09a increment C, K2: the Worker's backup module (worker/src/backup.js; TFAI-BDR-S3-001 §§2, 4; FSD 1.0 FU-1).

Runs worker/test/backup.test.mjs in Node against an isolated synthetic instance: a synthetic OpenPGP test key, one
active agent and one revoked agent registered through the Operator command, and the tfai_backup login as the backup
module's database. Then checks in K3 what the Worker's requests left: one released set, the refusals of the tools in
the backup history and the FU-1 refusals as audit events. Synthetic data only."""
import json
import os
import uuid

import pytest

from operations import bk_agent_client as sig
from .b19_world import Inst
from .conftest import synth_email
from .test_wp09a_backup import Key, bk_login, register_agent
from .test_worker import _uri, run_node

NODE_TESTS = 4
# the K3 check refusals worker/test/backup.test.mjs sends (the 503 binding refusals are not audited)
AUDITED = {"E-AGENT-MALFORMED": 7, "E-AGENT-UNKNOWN": 1, "E-AGENT-SIGNATURE": 2, "E-AGENT-STALE-REQUEST": 1,
           "E-AGENT-REPLAY": 1, "E-AGENT-REVOKED": 1}


@pytest.fixture(scope="module")
def wb(tmp_path_factory, bootstrapped):
    tmp = tmp_path_factory.mktemp("wp09a-worker")
    inst = Inst("wb", tmp).install()
    pw = tmp / "first.pw"
    pw.write_text(uuid.uuid4().hex)
    inst.manage("tfai_bootstrap", "--email", synth_email("first-wb"), "--password-file", str(pw))
    key = Key(tmp / "gnupg")
    inst.manage("tfai_bk", "key-register", "--public-key", str(key.public))
    code = register_agent(inst, "k4-worker")
    revoked = register_agent(inst, "k4-worker-revoked")
    inst.manage("tfai_bk", "agent-revoke", "--agent", sig.parse_code(revoked).agent_id)
    fixture = {"binding": inst.sql("SELECT public.tfai_op_instance_binding()")[0][0], "code": code,
               "revoked_code": revoked, "backup_dsn": _uri(bk_login(inst))}
    yield {"inst": inst, "env": dict(os.environ, TFAI_BK_FIXTURE=json.dumps(fixture)), "code": code}
    key.close()


@pytest.mark.req("OPS-009")
def test_worker_backup_module_against_k3(wb):
    inst = wb["inst"]
    out = run_node(wb["env"], "test/backup.test.mjs")
    assert "ℹ fail 0" in out and "ℹ cancelled 0" in out and f"ℹ pass {NODE_TESTS}" in out, out[-3000:]
    # what the Worker's requests left in K3
    sets = inst.sql("SELECT state FROM tfai_bk.backup_set")
    assert sets == [("RELEASED",)] and inst.sql("SELECT count(*) FROM tfai_bk.backup_part") == [(0,)]
    refused = inst.sql("SELECT detail ->> 'code', detail ->> 'method' FROM tfai_bk.backup_run WHERE outcome = 'REFUSED' "
                       "ORDER BY run_no")
    assert refused == [("E-BK-RELEASE-FIRST", "agent_backup_begin"), ("E-BK-DRIVE-NOT-VERIFIED", "agent_backup_release")]
    audited = dict(inst.sql("SELECT detail ->> 'code', count(*) FROM tfai_audit_event WHERE action = 'AGENT_REFUSED' "
                            "GROUP BY 1"))
    assert audited == AUDITED
    # the requests used the registration code's key, which never left K3 through the Worker
    agent_id = sig.parse_code(wb["code"]).agent_id
    assert inst.sql("SELECT count(*) FROM tfai_agent_nonce WHERE agent_id = %s", [agent_id])[0][0] >= 10
