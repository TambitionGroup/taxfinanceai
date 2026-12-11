"""Run relay (FC-08.06 → 08.07 → 08.08): start in the database, call the adapter outside any
transaction, write the result back through the guarded tool. ``call(tool, **input)`` is the H-1
call contract bound to the relaying session; this module never touches the database itself."""
from .adapters import ProviderError


def run_once(call, company_id, task_id, adapter):
    started = call("task_run_start", company_id=company_id, task_id=task_id, provider=adapter.provider)
    if not started.get("ok"):
        return started
    request = started["request"]
    try:
        response = adapter.invoke(request)
        payload = {"output": response["output"]}
    except ProviderError as err:
        payload = {"error": err.code}
    return call("task_run_result", company_id=company_id, run_id=started["run_id"], epoch=started["epoch"], **payload)
