"""B-16 Skill v2: permission delta, activation guard, company isolation and shipped template hashes
(FSD 0.3 FC-08.02–08.04; T08-03…T08-06). Synthetic companies only; MOCK providers only."""
import hashlib
import json
import re
import uuid
from pathlib import Path

import psycopg
import pytest

from .conftest import super_sql
from .fixtures import app_tx, make_user
from .mcp import code, ok
from .test_b03_membership import create_self, grant
from .test_b10_skills import activate, skill_company

ROOT = Path(__file__).resolve().parent.parent
MANIFEST = ROOT / "ops" / "release_manifest.json"
KEY = "TXN_CATEGORIZE_V1"


@pytest.fixture(scope="module")
def users(tmp_path_factory, bootstrapped):
    tmp = tmp_path_factory.mktemp("fx_b16")
    u = {k: make_user(k, tmp) for k in ("OWNER-A", "USER-A", "CPA-A", "USER-X", "OWNER-B")}
    for k in ("OWNER-A", "OWNER-B"):
        grant(u[k], "COMPANY_CREATE")
    return {"u": u}


def draft(sx, who="USER-A", **kw):
    return ok(sx["u"][who], "skill_draft", company_id=sx["A"], template_key=KEY, **kw)


def delta(sx, vid, who="OWNER-A"):
    return ok(sx["u"][who], "skill_delta", company_id=sx["A"], skill_version_id=vid)


def narrow_v1(users):
    """A company whose ACTIVE v1 is narrowed to MOCK_A and two data categories."""
    sx = skill_company(users)
    o, a = sx["owner"], sx["A"]
    v1 = activate(o, a, draft(sx, providers=["MOCK_A"], data_categories=["AMOUNTS", "TRANSACTIONS"])["skill_version_id"])
    return dict(sx, v1=v1)


# ---------------------------------------------------------------- FC-08.02 exact delta (T08-03)
@pytest.mark.tid("T08-03")
def test_v2_adding_a_category_and_a_provider_shows_the_exact_delta(users):
    sx = narrow_v1(users)
    v2 = draft(sx, providers=["MOCK_A", "MOCK_B"], data_categories=["AMOUNTS", "DESCRIPTIONS", "TRANSACTIONS"],
               max_calls=5)
    assert v2["status"] == "DRAFT" and v2["version_no"] == 3  # v0 from the fixture, v1 narrowed, v2 widened
    d = delta(sx, v2["skill_version_id"])
    dd = d["delta"]
    assert dd["prior_version_id"] == sx["v1"]
    assert dd["providers"] == {"added": ["MOCK_B"], "removed": []}
    assert dd["data_categories"] == {"added": ["DESCRIPTIONS"], "removed": []}
    assert dd["inputs"]["from"] == dd["inputs"]["to"] and dd["inputs"]["to"][0]["object_type"] == "TXN_LINES"
    assert dd["output_schema"] == {"from": "PROPOSAL_DRAFT_V1", "to": "PROPOSAL_DRAFT_V1"}
    assert dd["budget"]["from"]["max_calls"] == 10 and dd["budget"]["to"]["max_calls"] == 5
    assert d["delta_sha256"] == super_sql("SELECT encode(sha256(convert_to(%s::jsonb::text, 'UTF8')), 'hex')",
                                          [json.dumps(dd)])[0][0]  # the hash the Owner submits is of this exact delta
    # narrowing only within the shipped template; unknown or empty categories are refused
    for bad in (["AMOUNTS", "COUNTERPARTY_NAMES"], [], "AMOUNTS"):
        assert code(sx["u"]["USER-A"], "skill_draft", company_id=sx["A"], template_key=KEY, data_categories=bad) \
            == "E-SKILL-SPEC", bad
    # the delta of a removal is just as exact
    v3 = draft(sx, data_categories=["AMOUNTS"])
    assert delta(sx, v3["skill_version_id"])["delta"]["data_categories"] == {"added": [], "removed": ["TRANSACTIONS"]}


# ---------------------------------------------------------------- FC-08.03 activation guard (T08-04)
@pytest.mark.tid("T08-04")
def test_draft_cannot_run_and_an_owner_activates_only_the_delta_shown(users):
    sx = narrow_v1(users)
    u, a = sx["u"], sx["A"]
    v2 = draft(sx, providers=["MOCK_A", "MOCK_B"])["skill_version_id"]
    assert code(u["USER-A"], "task_create", company_id=a, skill_version_id=v2, line_ids=sx["lines"]) == "E-SKILL-INACTIVE"
    shown = delta(sx, v2)["delta_sha256"]
    assert code(u["OWNER-A"], "skill_activate", company_id=a, skill_version_id=v2, delta_sha256="0" * 64) == "E-VER-STALE"
    # the ACTIVE version changes after the delta was shown: the shown hash no longer equals the recomputed one
    v3 = draft(sx, max_calls=4)["skill_version_id"]
    activate(sx["owner"], a, v3)
    assert code(u["OWNER-A"], "skill_activate", company_id=a, skill_version_id=v2, delta_sha256=shown) == "E-VER-STALE"
    assert super_sql("SELECT status FROM tfai_skill_version WHERE id = %s", [v2])[0][0] == "DRAFT"
    # ACTIVE only with an Owner activation row, even through direct runtime SQL
    with pytest.raises(psycopg.Error, match="E-STATE-TRANSITION|permission denied"):
        with app_tx(u["OWNER-A"], a) as c:
            c.execute("UPDATE tfai_skill_version SET status = 'SUPERSEDED' WHERE id = %s", [v3])
            c.execute("UPDATE tfai_skill_version SET status = 'ACTIVE' WHERE id = %s", [v2])
    spec = super_sql("SELECT spec_sha256 FROM tfai_skill_version WHERE id = %s", [v2])[0][0]
    with pytest.raises(psycopg.Error, match="row-level security|permission denied"):
        with app_tx(u["OWNER-B"], a) as c:  # not a member of the company (WP-00: every member is an Owner)
            c.execute("INSERT INTO tfai_skill_activation (company_id, skill_version_id, spec_sha256, delta_sha256, actor_id) "
                      "VALUES (%s, %s, %s, %s, %s)", [a, v2, spec, "0" * 64, u["OWNER-B"].pk])
    fresh = delta(sx, v2)["delta_sha256"]
    r = ok(u["OWNER-A"], "skill_activate", company_id=a, skill_version_id=v2, delta_sha256=fresh)
    assert r["status"] == "ACTIVE" and r["superseded"] == v3
    act = super_sql("SELECT actor_id, delta_sha256 FROM tfai_skill_activation WHERE skill_version_id = %s", [v2])
    assert act == [(u["OWNER-A"].pk, fresh)]


# ---------------------------------------------------------------- FC-08.04 isolation (T08-05, T08-06)
@pytest.mark.tid("T08-05")
def test_company_skills_are_not_reachable_or_copyable_from_another_company(users):
    sx = narrow_v1(users)
    u = sx["u"]
    b = create_self(u["OWNER-B"], f"CO-B {uuid.uuid4().hex[:6]} Synthetic")
    for tool, kw in (("skill_delta", {}), ("skill_activate", {"delta_sha256": "0" * 64}),
                     ("task_create", {"line_ids": sx["lines"]})):
        assert code(u["OWNER-B"], tool, company_id=b, skill_version_id=sx["v1"], **kw) == "E-NOT-FOUND", tool
    assert ok(u["OWNER-B"], "skill_list", company_id=b)["skills"] == []
    # no tool or route copies, exports, imports or clones a Skill
    tools = [r[0] for r in super_sql("SELECT name || ' ' || description FROM tfai_tool")]
    assert not [t for t in tools if re.search(r"\b(copy|clone|import|export|share|transfer)\w*\b.*\bskill|\bskill\w*\b.*"
                                              r"\b(copy|clone|import|export|share|transfer)", t, re.I)]
    from django.urls import get_resolver
    assert not [n for n in get_resolver().reverse_dict.keys() if isinstance(n, str) and "skill" in n]
    # a forged row naming another company's version is refused by RLS
    with pytest.raises(psycopg.Error, match="row-level security|violates foreign key"):
        with app_tx(u["OWNER-B"], b) as c:
            c.execute("INSERT INTO tfai_skill_activation (company_id, skill_version_id, spec_sha256, delta_sha256, actor_id) "
                      "VALUES (%s, %s, %s, %s, %s)", [sx["A"], sx["v1"], "0" * 64, "0" * 64, u["OWNER-B"].pk])


CANARY = re.compile(r"CANARY|SYNTHETIC|@|\bCO-[A-Z]\b|\b\d{7,}\b|password|secret|token|sk-|OWNER-|USER-|CPA-", re.I)


@pytest.mark.tid("T08-06")
def test_shipped_templates_match_the_release_manifest_and_hold_no_client_content(users):
    manifest = json.loads(MANIFEST.read_text())
    shipped = {"skill_templates": {k: (v, s, e) for k, v, s, e in super_sql(
                   "SELECT key, version, sha256, enabled FROM tfai_skill_template")},
               "product_templates": {k: (v, s, e) for k, v, s, e in super_sql(
                   "SELECT id, version, sha256, enabled FROM tfai_product_template")}}
    for kind, rows in shipped.items():
        listed = {m["key"]: (m["version"], m["sha256"], m["enabled"]) for m in manifest[kind]}
        assert listed == rows, kind
    # the stored hash is the hash of the stored spec, and specs hold no fixture canary or client content
    for table, col in (("tfai_skill_template", "key"), ("tfai_product_template", "id")):
        for key, spec, sha in super_sql(f"SELECT {col}, spec::text, sha256 FROM {table}"):
            assert hashlib.sha256(spec.encode()).hexdigest() == sha, key
            if table == "tfai_skill_template":  # WP-07: the made-up ids of the examples and the package's own rules
                spec = re.sub(r"\b(\d)\1{7}-(?:\d{4}-){3}\1{12}\b", "", spec)
                spec = spec.replace("a password or a key into a text field", "").replace("E-TASK-STALE", "")
            assert not CANARY.search(spec), (key, CANARY.search(spec))
    # no test fixture canary is shipped in any product file
    from .test_b11_inventory import PRODUCT_APPS
    shipped_files = [f for d in PRODUCT_APPS + ("ops",) for f in (ROOT / d).rglob("*")
                     if f.is_file() and f.suffix in (".py", ".sql", ".json", ".sh", ".html", ".txt", ".toml")]
    assert len(shipped_files) > 50
    for f in shipped_files:
        assert "CANARY" not in f.read_text(errors="replace").upper(), f
    # activation is per company: activating in one company activates nothing elsewhere
    sx = narrow_v1(users)
    b = create_self(sx["u"]["OWNER-B"], f"CO-B {uuid.uuid4().hex[:6]} Synthetic")
    assert super_sql("SELECT count(*) FROM tfai_skill_activation WHERE company_id = %s", [sx["A"]])[0][0] == 2
    assert super_sql("SELECT count(*) FROM tfai_skill_activation WHERE company_id = %s", [b])[0][0] == 0
    assert code(sx["u"]["OWNER-B"], "task_create", company_id=b, skill_version_id=sx["v1"], line_ids=sx["lines"]) \
        == "E-NOT-FOUND"
