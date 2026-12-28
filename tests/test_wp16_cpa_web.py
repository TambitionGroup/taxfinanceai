"""WP-16, K2: the CPA page and the six tax kinds of the Registers page through the Worker (FU-73 to FU-79; TFAI-DEC-R1B-002).

Runs worker/test/cpa.test.mjs: the Worker unchanged in Node as tfai_app against an isolated synthetic instance with the company of
test_wp16_cpa.py and a web session of the Owner. Then checks what the forms left in K3. Synthetic data only."""
import hashlib
import json
import os
import re
import secrets

import psycopg
import pytest

from . import test_wp12_desk as desk
from .h2 import fid
from .step5_world import no_papers
from .test_wp02_intake import ag
from .test_wp09a_backup import binding_of, register_agent
from .test_wp13_invoices import web
from .test_wp16_cpa import TODAY, drive, full
from .test_worker import _uri, run_node
from operations import bk_agent_client as sig

NODE_TESTS = 8
SPEAKERS = ["tfai_tax_applies", "tfai_tax_returns", "tfai_tax_schedule", "tfai_tax_instalments", "tfai_cpa_why", "tfai_tax_calc", "tfai_tax_figures", "tfai_tax_word", "tfai_cca_classes"]


def sentences(inst):
    """Every whole English text that the functions behind the page can say; the parts put together there are in cpa.test.mjs."""
    said = [x[0] for x in inst.sql("SELECT says FROM tfai_tax_says()")]
    for (src,) in inst.sql("SELECT prosrc FROM pg_proc WHERE proname = ANY(%s) AND pronamespace = 'public'::regnamespace", [SPEAKERS]):
        src = re.sub(r"--[^\n]*", "", src)
        said += [x.replace("''", "'") for x in re.findall(r"'((?:[^']|'')*)'", src) if re.match(r"[A-Z0-9].*[a-z]{2}", x) and not x.endswith(" ") and not re.fullmatch(r"[0-9-]+ [a-z]+|[A-Z][a-z]+/[A-Z][a-z]+", x)]
    return sorted(set(said))


@pytest.fixture(scope="module")
def page(tmp_path_factory, bootstrapped):
    w = full(tmp_path_factory, "cpaweb")
    inst, bk = w["inst"], w["bk"]
    no_papers(inst)
    mp = pytest.MonkeyPatch()
    mp.setattr(desk, "call", lambda w_, method, body: ag(w_, method, body, when=TODAY))
    try:
        w.update(cred=sig.parse_code(register_agent(inst, "k4-wp16w", authority=False)), binding=binding_of(inst), main=fid("main"), drive={})
        desk.place(w, {"cid": bk.cid, "owner": bk.owner, "home": fid("home"), "roots": {}})
        drive(w)
        web(w, "cpa_package", fiscal_year=2025)
        drive(w)
    finally:
        mp.undo()
    binding = json.loads(inst.web_session(bk.owner)["binding"])
    token = secrets.token_urlsafe(32)

    def sha(text):
        return hashlib.sha256(text.encode()).hexdigest()

    with psycopg.connect(inst.app_dsn(), autocommit=True) as c:
        r = c.execute("SELECT tfai_web_session_open(%s::jsonb, %s, %s, %s)", [json.dumps(binding), sha(inst.web_subject(bk.owner)), sha(token), sha(sha(f"csrf:{token}"))]).fetchone()[0]
    assert r["ok"], r
    fixture = {"dsn": _uri(inst.app_dsn()), "token": token, "a": bk.cid, "out": str(tmp_path_factory.mktemp("wp16-web")), "says": sentences(inst), "binding": {**binding, "schema_head": binding["schema_head_min"]}}
    return {**w, "env": dict(os.environ, TFAI_WP16_FIXTURE=json.dumps(fixture))}


@pytest.mark.req("CLS-003")
@pytest.mark.req("TAX-003")
@pytest.mark.req("TAX-016")
@pytest.mark.req("TAX-017")
def test_the_page_shows_the_draft_takes_the_answers_and_orders_the_package(page):
    out = run_node(page["env"], "test/cpa.test.mjs")
    assert "ℹ fail 0" in out and "ℹ cancelled 0" in out and f"ℹ pass {NODE_TESTS}" in out, out[-6000:]
    inst, cid = page["inst"], page["bk"].cid
    now = lambda kind: [x[0] for x in inst.sql("SELECT content FROM tfai_register_now(%s, %s) ORDER BY id", [cid, kind])]
    year = [x for x in now("TAX_YEAR") if x["year_end"] == "2026-12-31"]
    assert len(year) == 1 and (year[0]["ccpc"], year[0]["aaii"], year[0]["loss_applied"]) == ("YES", 7000000, 500000)
    assert [(x["form"], x["code"], x["amount"], x["basis"]) for x in now("TAX_LINE")] == [("T2", "300", 80000000, "FILED")]
    assert [(x["type"], x["year"], x["state"]) for x in now("RETURN")] == [("T4A", 2026, "PREPARED")]
    assert [(x["name"], x["number"]) for x in now("ASSOCIATE")] == [("Holding Example Inc", "123456782 RC 0001")] or now("ASSOCIATE")[0]["number"].startswith("123456782")
    assert inst.sql("SELECT type, stage FROM tfai_cpa_package WHERE company_id = %s ORDER BY id", [cid]) == [("PACKAGE", "DONE"), ("PACKAGE", "COLLECT")]
