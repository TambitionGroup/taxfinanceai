"""WP-01 deployment profiles, hosting statement and governance documents (FSD 1.0 FU-9, FU-28; OPS-010, NFR-015,
OPS-014 (3), SET-001 installation guide).

OPS-010 runs on isolated synthetic instances (tests/b19_world.Inst): an ordinary installation with one database is
operated and backed up; a temporary recovery environment is created, restored into and removed, and the production
database is unchanged (row counts and content hashes of every table). The R0 backup and restore commands are used;
the WP-09a backup replaces them later (NFR-013 (3) and the drill there)."""
import json
import re
import secrets
import subprocess
import sys
from pathlib import Path

import pytest

from .b19_world import Inst, age_keys
from .conftest import super_sql, synth_email

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "tools"))
import release_evidence as rev  # noqa: E402

GUIDE = ROOT / "docs" / "runbook" / "TFAI_Installation_Guide.md"
RUNBOOK = ROOT / "docs" / "runbook" / "TFAI_Runbook.md"
HOSTING_DOC = ROOT / "docs" / "architecture" / "TFAI_Hosting_and_Recovery_Targets.md"


def section(text, heading):
    """The body of the Markdown section whose heading starts with ``heading`` (up to the next heading of that level)."""
    level = heading.split(" ")[0]
    m = re.search(rf"^{re.escape(heading)}.*?$(.*?)(?=^{level} |\Z)", text, re.M | re.S)
    assert m, heading
    return m.group(1)


def table_state(inst):
    """Row count and content hash of every table of the instance's public schema."""
    tables = [r[0] for r in inst.sql("SELECT c.relname FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace "
                                     "WHERE n.nspname = 'public' AND c.relkind IN ('r', 'p') ORDER BY 1")]
    return {t: inst.sql(f"SELECT count(*), md5(coalesce(string_agg(x::text, '|' ORDER BY x::text), '')) "
                        f"FROM public.{t} x")[0] for t in tables}


# ---------------------------------------------------------------- OPS-010
@pytest.mark.req("OPS-010")
def test_ordinary_installation_uses_one_database_and_a_removed_recovery_environment_leaves_it_unchanged(
        tmp_path, bootstrapped):
    prod = Inst("ord", tmp_path).install()
    pw = tmp_path / "first.pw"
    pw.write_text(secrets.token_urlsafe(18))
    prod.manage("tfai_bootstrap", "--email", synth_email("first-ord"), "--password-file", str(pw))
    owner = prod.user("owner-ord")
    prod.manage("tfai_entitlement", "--email", owner["email"], "--grant", "COMPANY_CREATE")
    cids = [prod.ok(owner, "company_create", legal_name=f"CO-ORD{i} Synthetic Ltd")["company_id"] for i in (1, 2)]
    assert {c["company_id"] for c in prod.ok(owner, "company_list")["companies"]} == set(cids)
    # operated and backed up with this one database only: no QA environment, no second database
    prod.manage("tfai_maintenance", "--on")
    key, pub = age_keys(tmp_path)
    archive = tmp_path / "ord.tfai.age"
    prod.manage("tfai_backup", "--out", str(archive), "--recipient", pub)
    prod.manage("tfai_maintenance", "--off")
    before = table_state(prod)
    # the temporary recovery environment: created, restored into, checked, removed
    drill = Inst("drl", tmp_path).install()
    out = drill.manage("tfai_restore", "--archive", str(archive), "--identity", str(key))
    assert "RESTORED_QUARANTINE" in out.stdout
    assert {r[0] for r in drill.sql("SELECT id::text FROM tfai_company")} == set(cids)
    super_sql(f'DROP DATABASE "{drill.db}" WITH (FORCE)')
    assert super_sql("SELECT count(*) FROM pg_database WHERE datname = %s", [drill.db]) == [(0,)]
    assert table_state(prod) == before  # counts and hashes equal


@pytest.mark.req("OPS-010", "SET-001")
def test_the_installation_guide_has_one_path_per_profile_and_only_the_maintainer_adds_qa():
    text = GUIDE.read_text(encoding="utf-8")
    for profile in ("ORDINARY", "CPA", "MAINTAINER"):
        assert re.search(rf"^## [0-9]+\. {profile}$", text, re.M), profile
    ordinary, cpa = section(text, "## 2. ORDINARY"), section(text, "## 3. CPA")
    for qa in ("QA Neon", "QA Worker", "qa_run", "TFAI_QA_Test_Script"):
        assert qa not in ordinary and qa not in cpa, qa
    assert "never needs a second database or the QA environment" in ordinary
    maint = section(text, "## 4. MAINTAINER")
    assert "Neon project for QA" in maint and "QA Worker" in maint and "TFAI_QA_Test_Script.md" in maint
    assert "one user" in text and "tfai_provision_user` refuses" in text
    # only the single-user installation: no step creates another account or sends an invitation
    assert not re.search(r"tfai_provision_user --|member_invite\(|invitation_accept|--grant CPA_CLIENT_CREATE", text)


# ---------------------------------------------------------------- NFR-015
def hosting_block():
    m = re.search(r'```json\n"hosting": (\{.*?\})\n```', HOSTING_DOC.read_text(encoding="utf-8"), re.S)
    assert m
    return json.loads(m.group(1))


@pytest.mark.req("NFR-015")
def test_the_architecture_and_the_runbook_state_region_worker_drive_rpo_and_rto():
    hosting = hosting_block()
    assert set(hosting) == set(rev.HOSTING_KEYS)
    runbook = section(RUNBOOK.read_text(encoding="utf-8"), "## 0. Hosting locations and recovery targets")
    for row in ("Database region", "Worker deployment", "Google Drive location", "RPO target", "RTO target"):
        assert re.search(rf"^\| {row} \| \S", runbook, re.M), row
    assert "AWS US East 2 (Ohio)" in runbook and "aws-us-east-2" in hosting["database_region"]
    assert "24 hours" in runbook and hosting["rpo_target"] == "24 hours"
    assert "2 working days" in runbook and hosting["rto_target"] == "2 working days"
    assert "TFAI_Hosting_and_Recovery_Targets.md" in runbook


@pytest.mark.req("NFR-015")
def test_a_release_record_without_the_hosting_values_fails_its_pre_deployment_check(tmp_path):
    rel = {"schema": rev.RELEASE_SCHEMA, "release": "R1a", "release_commit": "c" * 40,
           "rtm_diff_link": "https://example.invalid/rtm-diff", "evidence_dir": "ev", "evidence_index": [],
           "claimed_status": {}, "timeline": []}
    gaps = rev.check_release(rel, tmp_path)["pre_deployment"]
    assert {f"hosting.{k} is missing (NFR-015)" for k in rev.HOSTING_KEYS} <= set(gaps)
    for placeholder in ("", "TBD", "REPLACE_AT_DEPLOY", "<region>", None, 7):
        bad = dict(rel, hosting=dict(hosting_block(), database_region=placeholder))
        assert "hosting.database_region is missing (NFR-015)" in rev.check_release(bad, tmp_path)["pre_deployment"]
    good = rev.check_release(dict(rel, hosting=hosting_block()), tmp_path)["pre_deployment"]
    assert not [g for g in good if g.startswith("hosting.")]
    tmpl = json.loads((ROOT / "governance/templates/TFAI_Release_Record_Template.json").read_text(encoding="utf-8"))
    assert set(tmpl["hosting"]) == set(rev.HOSTING_KEYS) and set(tmpl["hosting"].values()) == {None}


# ---------------------------------------------------------------- OPS-014 (3)
@pytest.mark.req("OPS-014")
def test_readme_docs_lists_the_governance_documents_as_markdown_in_git():
    """(3): README_DOCS lists the governance documents and they are Markdown files in Git; tables that are data
    (register, RTM, field rules) stay CSV; nothing points to a Google Doc, a .docx or a .yaml settings file."""
    text = (ROOT / "README_DOCS.md").read_text(encoding="utf-8")
    links = re.findall(r"\]\(([^)#]+)\)", text)
    assert links
    for link in links:
        assert not link.startswith("http"), link
        path = ROOT / link
        assert path.exists(), link
        if path.is_file():
            assert path.suffix in (".md", ".csv"), link
    governance = [ROOT / ln for ln in links if ln.startswith("governance/") or ln in ("CLAUDE.md", "AGENTS.md")]
    assert ROOT / "governance/DEVOPS.md" in governance and ROOT / "governance/decisions/" in governance
    assert all(p.suffix == ".md" for p in (ROOT / "governance" / "decisions").iterdir() if p.is_file())
    tracked = subprocess.run(["git", "ls-files"], cwd=ROOT, capture_output=True, text=True, check=True).stdout.split()
    assert not [f for f in tracked if f.endswith("tfai-company.yaml")] and "docs.google.com" not in text


# ---------------------------------------------------------------- SET-001: no second active account (WP-00 residual)
@pytest.mark.req("SET-001")
def test_reactivating_an_account_while_another_is_active_is_refused(tmp_path, bootstrapped):
    """WP-00 build note §2 item 8: tfai_account --reactivate cannot bring back a second active account."""
    inst = Inst("rea", tmp_path).install()
    pw = tmp_path / "first.pw"
    pw.write_text(secrets.token_urlsafe(18))
    first = synth_email("first-rea")
    inst.manage("tfai_bootstrap", "--email", first, "--password-file", str(pw))
    other = inst.user("former-rea")  # an R0 account, written by the harness (no product path creates one)
    assert "DEACTIVATED" in inst.manage("tfai_account", "--email", other["email"], "--deactivate").stdout
    refused = inst.manage("tfai_account", "--email", other["email"], "--reactivate", check=False)
    assert refused.returncode != 0 and "E-SECOND-USER" in refused.stderr
    assert inst.sql("SELECT is_active FROM auth_user WHERE email = %s", [other["email"]]) == [(False,)]
    # with the first account deactivated, the other one may come back, and then the first may not
    inst.manage("tfai_account", "--email", first, "--deactivate")
    assert "REACTIVATED" in inst.manage("tfai_account", "--email", other["email"], "--reactivate").stdout
    again = inst.manage("tfai_account", "--email", first, "--reactivate", check=False)
    assert again.returncode != 0 and "E-SECOND-USER" in again.stderr
    assert inst.sql("SELECT count(*) FROM auth_user WHERE is_active") == [(1,)]
