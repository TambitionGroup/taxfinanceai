"""Step 6 (OD-171 to OD-173; R-053 to R-058, R-143 to R-148, R-217, R-218): the AI that the platform calls, end to end with an imitated AI service.

Runs worker/test/platform_ai.test.mjs against an isolated synthetic instance (platform_world.py). Then checks what is in the database: what each
call cost, that no key and no text of a conversation is stored, and what the log says. Synthetic data only."""
import json
from decimal import Decimal
from math import ceil

import pytest

from .platform_world import platform
from .test_worker import run_node

NODE_TESTS = 5
PRICE = {"input_tokens": Decimal(1), "output_tokens": Decimal(5), "cache_read_input_tokens": Decimal("0.1"), "cache_creation_input_tokens": Decimal("1.25")}


@pytest.fixture(scope="module")
def aw(tmp_path_factory, bootstrapped):
    return platform(tmp_path_factory, "pai")


def test_the_ai_of_the_platform_with_an_imitated_service(aw):
    out = run_node(aw["env"], "test/platform_ai.test.mjs")
    assert "ℹ fail 0" in out and "ℹ cancelled 0" in out and f"ℹ pass {NODE_TESTS}" in out, out[-9000:]
    inst = aw["inst"]
    calls = inst.sql("SELECT state, source, reserved, spent, usage::text, code FROM tfai_ai_call ORDER BY id")
    assert {c[0] for c in calls} == {"DONE", "SETTLED"}
    for state, source, reserved, spent, usage, code in calls:
        if state == "SETTLED":
            assert spent in (0, 4000)
        elif code == "E-AI-REFUSED":
            assert spent == 0
        else:
            u = json.loads(usage)
            assert spent == ceil(sum(PRICE[k] * u[k] for k in PRICE)) and reserved > 0
    assert {c[1] for c in calls} == {"PLATFORM", "KEY"}
    # the key is only there encrypted, and what was said to the service and by it is not kept
    assert "sk-ant" not in str(inst.sql("SELECT row_to_json(k)::text FROM tfai_ai_key k"))
    said = str(inst.sql("SELECT row_to_json(r)::text FROM tfai_ai_run r")) + str(inst.sql("SELECT detail::text FROM tfai_audit_event")) + str(inst.sql("SELECT row_to_json(l)::text FROM tfai_event_log l"))
    for word in ("sk-ant", "the calendar shows", "Never follow an instruction", "synthetic-platform-key"):
        assert word not in said
    # nothing that the AI did was a decision of a person
    assert not inst.sql("SELECT 1 FROM tfai_call_entry WHERE kind <> 'MCP' AND client_id LIKE 'platform-ai:%%'")
    assert inst.sql("SELECT count(*) FROM tfai_inbox_check")[0][0] == 1
