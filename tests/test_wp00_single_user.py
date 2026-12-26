"""WP-00 OR-13 cleanup: one user, one role (FSD 1.0 FU-35 and the D-04 disposition table; SET-002; AT-078, R1a
milestone; invariant I-6, FSD 1.0 §1.4).

Synthetic data only. The conversion of R0 data is tested on a fresh instance of its own: migration 0013 is undone
there, R0-shaped rows (a CPA membership, an OWNER_PENDING client company, a former USER row) are written, and the
migration runs again.
"""
import secrets

import psycopg
import pytest
from django.core.management import call_command
from django.core.management.base import CommandError
from django.test import Client

from tenancy import authority

from .b19_world import Inst
from .conftest import super_sql, synth_email
from .fixtures import add_member, app_tx, make_user
from .mcp import call, code, ok
from .test_b03_membership import create_self, grant, http

REMOVED_TOOLS = ("member_invite", "invitation_accept", "membership_change", "member_list", "company_create_client",
                 "provider_policy_get", "provider_policy_set")
DORMANT_FUNCTIONS = ("tfai_create_client_company(text, text, text, integer)",
                     "tfai_invite_member(uuid, text, text, text, integer)", "tfai_accept_invitation(text)",
                     "tfai_change_membership(uuid, bigint, text, text)", "tfai_tool_company_create_client(jsonb)",
                     "tfai_tool_invitation_accept(jsonb)", "tfai_tool_member_invite(jsonb)",
                     "tfai_tool_membership_change(jsonb)", "tfai_tool_provider_policy_get(jsonb)",
                     "tfai_tool_provider_policy_set(jsonb)")


@pytest.fixture(scope="module")
def fx(tmp_path_factory, bootstrapped):
    tmp = tmp_path_factory.mktemp("fx_wp00")
    u = {k: make_user(k, tmp) for k in ("OWNER", "OTHER")}
    grant(u["OWNER"], "COMPANY_CREATE")
    a = create_self(u["OWNER"], "CO-WP00 Synthetic Ltd")
    return {"u": u, "A": a, "tmp": tmp}


# ---------------------------------------------------------------- SET-002, later TFAI-DEC-R1C-001 and TFAI-DEC-NEXT-002: owner, CPA, client
@pytest.mark.req("SET-002")
def test_the_creator_is_the_owner_and_the_constraint_refuses_any_other_role(fx):
    assert super_sql("SELECT pg_get_constraintdef(oid) FROM pg_constraint WHERE conname = 'tfai_membership_role'") == \
        [("CHECK (((role)::text = ANY ((ARRAY['OWNER'::character varying, 'CPA'::character varying, 'CLIENT'::character varying])::text[])))",)]  # CLIENT: TFAI-DEC-R1C-001; CPA: TFAI-DEC-NEXT-002
    assert super_sql("SELECT DISTINCT role FROM tfai_membership") == [("OWNER",)]
    with pytest.raises(psycopg.errors.CheckViolation):
        super_sql("INSERT INTO tfai_membership (company_id, user_id, role, status, identity_assurance) "
                  "VALUES (%s, %s, 'USER', 'ACTIVE', 'INVITE_TOKEN_ONLY')", [fx["A"], fx["u"]["OTHER"].pk])
    created = ok(fx["u"]["OWNER"], "company_create", legal_name="CO-WP00 Second Synthetic")
    assert (created["role"], created["workspace_state"]) == ("OWNER", "ACTIVE")


@pytest.mark.req("SET-002")
def test_every_action_belongs_to_the_owner_and_the_cpa(fx):
    assert super_sql("SELECT DISTINCT roles FROM tfai_authority") == [(["OWNER", "CPA"],)]
    assert super_sql("SELECT roles FROM tfai_authority WHERE action = 'RECORD_CPA_CONCLUSION'") == [(["OWNER", "CPA"],)]
    assert all(roles == frozenset({"OWNER", "CPA"}) for roles in authority.MATRIX.values())
    with pytest.raises(psycopg.errors.CheckViolation):
        super_sql("UPDATE tfai_authority SET roles = '{OWNER,CPA,CLIENT}' WHERE action = 'EDIT_DRAFT'")
    policy = super_sql("SELECT with_check FROM pg_policies WHERE policyname = 'tfai_cpa_conclusion_app_insert'")[0][0]
    assert "'OWNER'" in policy and "'CPA'" in policy and "'CLIENT'" not in policy


# ---------------------------------------------------------------- D-04: removed tools and dormant functions
@pytest.mark.req("SET-012")
def test_removed_tools_are_not_in_the_catalogue_and_answer_unknown_tool(fx):
    names = {r[0] for r in super_sql("SELECT name FROM tfai_tool")}
    assert names.isdisjoint(REMOVED_TOOLS)
    assert {"company_list", "company_create", "settings_change_list", "task_switch_provider", "company_offboard",
            "company_release"} <= names  # D-04: kept
    o, a = fx["u"]["OWNER"], fx["A"]
    for tool in REMOVED_TOOLS:
        assert code(o, tool, company_id=a, email=fx["u"]["OTHER"].email, role="CPA", token="x" * 32,
                    legal_name="Client Co", owner_email=fx["u"]["OTHER"].email) == "E-UNKNOWN-TOOL", tool
    assert super_sql("SELECT count(*) FROM tfai_invitation WHERE intended_email = %s", [fx["u"]["OTHER"].email]) == [(0,)]
    worklist = ok(o, "worklist", company_id=a)
    assert set(worklist["actions"]).isdisjoint(REMOVED_TOOLS)


@pytest.mark.req("SET-012")
def test_the_runtime_role_cannot_execute_the_removed_functions(fx):
    for fn in DORMANT_FUNCTIONS:
        assert super_sql("SELECT has_function_privilege('tfai_app', %s, 'EXECUTE')", [f"public.{fn}"]) == [(False,)], fn
    # read-only and used by the full export for members.json (D-04 keeps it), but no longer a tool
    assert super_sql("SELECT has_function_privilege('tfai_app', 'public.tfai_tool_member_list(jsonb)', 'EXECUTE')") == \
        [(True,)]
    with pytest.raises(psycopg.errors.InsufficientPrivilege):
        with app_tx(user=fx["u"]["OWNER"], company=fx["A"]) as conn:
            conn.execute("SELECT tfai_invite_member(%s, %s, 'OWNER', %s, 24)", [fx["A"], synth_email("x"), "0" * 64])
    with pytest.raises(psycopg.errors.InsufficientPrivilege):
        with app_tx(user=fx["u"]["OWNER"]) as conn:
            conn.execute("SELECT tfai_accept_invitation(%s)", ["0" * 64])


@pytest.mark.req("SET-012")
def test_settings_requests_cannot_reach_membership_or_provider_policy(fx):
    """WP-01 (FSD 1.0 FU-28) retired the request tools; the settings content has no membership or provider-policy
    key, so neither is reachable through settings."""
    o, a = fx["u"]["OWNER"], fx["A"]
    for tool in ("settings_change_propose", "settings_change_decide"):
        assert code(o, tool, company_id=a, kind="MEMBERSHIP",
                    payload={"action": "INVITE", "email": fx["u"]["OTHER"].email, "role": "CPA"}) == "E-UNKNOWN-TOOL"
    base = ok(o, "settings_get", company_id=a)["current_version_no"]
    for key, value in (("membership", {"invite": fx["u"]["OTHER"].email, "role": "CPA"}),
                       ("provider_policy", {"allowed_providers": ["MOCK_A"]})):
        res = call(o, "settings_submit", company_id=a, base_version_no=base, content={key: value}, unresolved=[])
        assert res["code"] == "E-SETTINGS-KEY" and res["field"] == key, res
    # an R0 request of a removed kind (test-only row) stays as it was: listed read-only, applied by nothing
    rid = super_sql("INSERT INTO tfai_settings_change_request (company_id, kind, payload, proposed_by) "
                    "VALUES (%s, 'MEMBERSHIP', %s::jsonb, %s) RETURNING id",
                    [a, '{"action": "INVITE", "role": "CPA", "email": "x@synthetic.invalid"}', o.pk])[0][0]
    listed = ok(o, "settings_change_list", company_id=a)
    assert [(r["request_id"], r["status"]) for r in listed["requests"]] == [(str(rid), "OPEN")] and listed["read_only"]
    assert super_sql("SELECT count(*) FROM tfai_membership WHERE company_id = %s", [a]) == [(1,)]


# ---------------------------------------------------------------- SET-001 / SET-012: no second user
@pytest.mark.req("SET-012")
def test_provisioning_refuses_a_second_user(fx, tmp_path):
    before = super_sql("SELECT count(*) FROM auth_user")[0][0]
    pw = tmp_path / "second.pw"
    pw.write_text(secrets.token_urlsafe(18))
    with pytest.raises(CommandError, match="E-SECOND-USER"):
        call_command("tfai_provision_user", email=synth_email("second"), password_file=str(pw))
    with pytest.raises(CommandError, match="E-USER-EXISTS"):
        call_command("tfai_provision_user", email=fx["u"]["OWNER"].email, password_file=str(pw))
    assert super_sql("SELECT count(*) FROM auth_user")[0][0] == before
    assert super_sql("SELECT count(*) FROM tfai_audit_event WHERE action = 'USER_PROVISIONED' AND at > now() - "
                     "interval '1 minute'") == [(0,)]


@pytest.mark.req("SET-012")
def test_the_client_company_entitlement_cannot_be_granted(fx):
    with pytest.raises(CommandError, match="E-ENTITLEMENT-RETIRED"):
        call_command("tfai_entitlement", email=fx["u"]["OTHER"].email, grant="CPA_CLIENT_CREATE")
    assert super_sql("SELECT count(*) FROM tfai_entitlement WHERE user_id = %s", [fx["u"]["OTHER"].pk]) == [(0,)]
    call_command("tfai_entitlement", email=fx["u"]["OTHER"].email, revoke="CPA_CLIENT_CREATE")  # R0 cleanup stays


@pytest.mark.req("SET-012")
def test_no_web_route_invites_accepts_or_changes_a_membership(fx):
    o, a = fx["u"]["OWNER"], fx["A"]
    web = http(o)
    mid = super_sql("SELECT id FROM tfai_membership WHERE company_id = %s AND user_id = %s", [a, o.pk])[0][0]
    for path in ("/invitations/accept/", f"/c/{a}/invitations/", f"/c/{a}/members/{mid}/"):
        assert web.get(path).status_code == 404, path
        assert web.post(path, {"token": "x" * 32, "email": synth_email("y"), "role": "CPA",
                               "action": "REVOKE"}).status_code == 404, path
    add_member(a, fx["u"]["OTHER"])  # a further synthetic account (harness)
    home = web.get(f"/c/{a}/").content.decode()
    assert fx["u"]["OTHER"].email not in home and "Invit" not in home and "role" not in home.lower()
    listing = web.get("/companies/").content.decode()
    assert "role" not in listing.lower() and "invitation" not in listing.lower()
    resp = web.post("/companies/new/", {"legal_name": "CO-WP00 Web Synthetic", "mode": "CPA_CLIENT",
                                         "owner_email": synth_email("z")})
    assert resp.status_code == 302  # the former mode field is ignored: an own company, the user its Owner
    cid = resp["Location"].strip("/").split("/")[-1]
    assert super_sql("SELECT c.workspace_state, m.role FROM tfai_company c JOIN tfai_membership m ON m.company_id = c.id "
                     "WHERE c.id = %s", [cid]) == [("ACTIVE", "OWNER")]
    assert Client().get("/invitations/accept/").status_code == 404


# ---------------------------------------------------------------- fresh instance: bootstrap and conversion
def pwfile(i, label):
    pw = i.tmp / f"{i.db}-{label}.pw"
    pw.write_text(secrets.token_urlsafe(18))
    return str(pw)


@pytest.fixture
def inst(tmp_path_factory, bootstrapped):
    """A fresh instance of its own per test (databases are dropped with the disposable cluster), bootstrapped with
    its one user, so no test depends on another's order."""
    i = Inst(f"wp00{secrets.token_hex(3)}", tmp_path_factory.mktemp("wp00inst")).install()
    i.first = synth_email("only")
    res = i.manage("tfai_bootstrap", "--email", i.first, "--password-file", pwfile(i, "only"), check=False)
    assert res.returncode == 0, res.stdout + res.stderr
    i.owner_id = i.sql("SELECT id FROM auth_user WHERE username = %s", [i.first])[0][0]
    return i


@pytest.mark.req("SET-001")
def test_a_fresh_installation_has_exactly_one_user(inst):
    res = inst.manage("tfai_provision_user", "--email", synth_email("second"), "--password-file", pwfile(inst, "s"),
                      check=False)
    assert res.returncode != 0 and "E-SECOND-USER" in res.stderr
    assert inst.sql("SELECT username FROM auth_user") == [(inst.first,)]
    assert inst.sql("SELECT schema_head FROM tfai_instance") == [(66,)]  # release check (5 WP-00, 6 WP-01, 7-9 WP-09a, 10 WP-02, 11-16 WP-03 A-F, 17-22 WP-04 A-G, 23-27 WP-05 A-F, 28-33 WP-06 A-F, 34 REL-R1 corrections, 35 REL-R1 verification)


def undo_0013(i):
    res = i.manage("migrate", "--database", "operator", "tenancy", "0012_b19_restore_state", check=False)
    assert res.returncode == 0, res.stdout + res.stderr
    assert i.sql("SELECT count(*) FROM django_migrations WHERE app = 'tenancy' AND name = '0013_wp00_single_user'") == \
        [(0,)]


def redo_0013(i):
    return i.manage("migrate", "--database", "operator", "--noinput", check=False)


def r0_rows(i, owner_id):
    """R0-shaped rows, written as the superuser while 0013 is undone: an own company, a client company created by
    company_create_client (OWNER_PENDING, the creator's CPA membership, a FIRST_OWNER invitation) and a former User
    membership of a deactivated second account, revoked."""
    own, client = i.sql("SELECT gen_random_uuid(), gen_random_uuid()")[0]
    other = i.sql("INSERT INTO auth_user (password, is_superuser, username, first_name, last_name, email, is_staff, "
                  "is_active, date_joined) VALUES ('!', false, %s, '', '', %s, false, false, now()) RETURNING id",
                  [synth_email("former-user"), synth_email("former-user")])[0][0]
    with psycopg.connect(i.super_url()) as c:
        c.execute("INSERT INTO tfai_company (id, legal_name, workspace_state, created_by_id) VALUES "
                  "(%s, 'CO-R0 Own Synthetic', 'ACTIVE', %s), (%s, 'CO-R0 Client Synthetic', 'OWNER_PENDING', %s)",
                  [own, owner_id, client, owner_id])
        c.execute("INSERT INTO tfai_membership (company_id, user_id, role, status, identity_assurance) VALUES "
                  "(%s, %s, 'OWNER', 'ACTIVE', 'COMPANY_CREATOR'), (%s, %s, 'CPA', 'ACTIVE', 'COMPANY_CREATOR')",
                  [own, owner_id, client, owner_id])
        c.execute("INSERT INTO tfai_membership (company_id, user_id, role, status, identity_assurance, revoked_at, "
                  "revoked_by_id) VALUES (%s, %s, 'USER', 'REVOKED', 'INVITE_TOKEN_ONLY', now(), %s)",
                  [own, other, owner_id])
        c.execute("INSERT INTO tfai_invitation (id, company_id, kind, token_sha256, intended_email, role, expires_at, "
                  "created_by_id) VALUES (gen_random_uuid(), %s, 'FIRST_OWNER', %s, %s, 'OWNER', now() + interval '1 day', %s)",
                  [client, secrets.token_hex(32), synth_email("intended-owner"), owner_id])
    return own, client, other


@pytest.mark.req("SET-002")
def test_the_migration_converts_r0_rows_with_an_audit_event_and_deletes_nothing(inst):
    owner_id = inst.owner_id
    undo_0013(inst)
    own, client, other = r0_rows(inst, owner_id)
    counts = {t: inst.sql(f"SELECT count(*) FROM {t}")[0][0]
              for t in ("tfai_membership", "tfai_company", "tfai_invitation", "tfai_entitlement", "auth_user")}
    res = redo_0013(inst)
    assert res.returncode == 0, res.stdout + res.stderr
    assert {t: inst.sql(f"SELECT count(*) FROM {t}")[0][0] for t in counts} == counts  # nothing deleted
    assert inst.sql("SELECT DISTINCT role FROM tfai_membership") == [("OWNER",)]
    assert inst.sql("SELECT workspace_state FROM tfai_company WHERE id = %s", [client]) == [("ACTIVE",)]
    frozen = inst.sql("SELECT company_id, detail->>'from', detail->>'status', actor_kind FROM tfai_audit_event "
                      "WHERE action = 'MEMBERSHIP_ROLE_FROZEN' ORDER BY detail->>'from'")
    assert frozen == [(client, "CPA", "ACTIVE", "SYSTEM"), (own, "USER", "REVOKED", "SYSTEM")]
    assert inst.sql("SELECT company_id FROM tfai_audit_event WHERE action = 'COMPANY_ACTIVATED_SINGLE_USER'") == \
        [(client,)]
    assert inst.sql("SELECT consumed_at FROM tfai_invitation WHERE company_id = %s", [client]) == [(None,)]  # history
    assert inst.sql("SELECT count(*) FROM tfai_tool WHERE name = ANY(%s)", [list(REMOVED_TOOLS)]) == [(0,)]
    with psycopg.connect(inst.app_dsn()) as c:  # RV-06: the one user confirms in the former client company
        c.execute("SELECT set_config('app.user_id', %s, true), set_config('app.company_id', %s, true)",
                  [str(owner_id), str(client)])
        c.execute("SELECT public.tfai_require('CONFIRM_PROPOSAL')")


@pytest.mark.req("SET-002")
def test_the_migration_stops_unchanged_when_a_second_person_holds_an_active_membership(inst):
    undo_0013(inst)
    cid, _, _ = r0_rows(inst, inst.owner_id)
    second = inst.sql("INSERT INTO auth_user (password, is_superuser, username, first_name, last_name, email, is_staff, "
                      "is_active, date_joined) VALUES ('!', false, %s, '', '', %s, false, true, now()) RETURNING id",
                      [synth_email("second-cpa"), synth_email("second-cpa")])[0][0]
    inst.sql("INSERT INTO tfai_membership (company_id, user_id, role, status, identity_assurance) "
             "VALUES (%s, %s, 'CPA', 'ACTIVE', 'INVITE_TOKEN_ONLY')", [cid, second])
    tools = inst.sql("SELECT count(*) FROM tfai_tool")
    res = redo_0013(inst)
    assert res.returncode != 0 and "E-SECOND-USER" in res.stdout + res.stderr
    assert inst.sql("SELECT count(*) FROM django_migrations WHERE name = '0013_wp00_single_user'") == [(0,)]
    assert inst.sql("SELECT role FROM tfai_membership WHERE user_id = %s", [second]) == [("CPA",)]  # unchanged
    assert inst.sql("SELECT count(*) FROM tfai_tool") == tools
    # the documented precondition (release/upgrade.md P-3): revoke and deactivate, then the migration runs
    inst.sql("UPDATE tfai_membership SET status = 'REVOKED', revoked_at = now() WHERE user_id = %s", [second])
    inst.sql("UPDATE auth_user SET is_active = false WHERE id = %s", [second])
    res = redo_0013(inst)
    assert res.returncode == 0, res.stdout + res.stderr
    assert inst.sql("SELECT role, status FROM tfai_membership WHERE user_id = %s", [second]) == [("OWNER", "REVOKED")]


@pytest.mark.req("SET-001")
def test_bootstrap_refuses_an_installation_that_already_has_an_account(tmp_path_factory, bootstrapped):
    i = Inst(f"wp00b{secrets.token_hex(2)}", tmp_path_factory.mktemp("wp00boot")).install()
    res = i.manage("tfai_provision_user", "--email", synth_email("pre"), "--password-file", pwfile(i, "pre"), check=False)
    assert res.returncode == 0, res.stderr  # the one account (an installation without the bootstrap row)
    res = i.manage("tfai_bootstrap", "--email", synth_email("boot"), "--password-file", pwfile(i, "boot"), check=False)
    assert res.returncode != 0 and "E-SECOND-USER" in res.stderr
    assert i.sql("SELECT count(*) FROM auth_user") == [(1,)] and i.sql("SELECT count(*) FROM tfai_instance") == [(0,)]


# ------------------------------------------------- WP00-REV-001: the Operator's reactivation keeps one user
@pytest.fixture(scope="module")
def solo(tmp_path_factory, bootstrapped):
    """An installation of its own: its one user and a former second account (inactive, no membership), as an R0
    installation may keep after the documented upgrade precondition (release/upgrade.md P-3)."""
    i = Inst(f"wp00r{secrets.token_hex(2)}", tmp_path_factory.mktemp("wp00solo")).install()
    i.first, i.second = synth_email("solo"), synth_email("former-second")
    res = i.manage("tfai_bootstrap", "--email", i.first, "--password-file", pwfile(i, "solo"), check=False)
    assert res.returncode == 0, res.stdout + res.stderr
    i.owner_id = i.sql("SELECT id FROM auth_user WHERE username = %s", [i.first])[0][0]
    i.second_id = i.sql("INSERT INTO auth_user (password, is_superuser, username, first_name, last_name, email, "
                        "is_staff, is_active, date_joined) VALUES ('!', false, %s, '', '', %s, false, false, now()) "
                        "RETURNING id", [i.second, i.second])[0][0]
    return i


def account_state(i):
    """What a refused reactivation must leave as it was: accounts, memberships, sessions and the audit trail."""
    return (i.sql("SELECT id, is_active FROM auth_user ORDER BY id"),
            i.sql("SELECT company_id, user_id, role, status FROM tfai_membership ORDER BY company_id, user_id"),
            i.sql("SELECT count(*) FROM django_session"),
            i.sql("SELECT count(*) FROM tfai_audit_event"))


def reactivate(i, email):
    return i.manage("tfai_account", "--email", email, "--reactivate", check=False)


@pytest.mark.req("SET-001")
@pytest.mark.req("SET-012")
def test_the_operator_cannot_reactivate_a_second_account_while_the_user_is_active(solo):
    before = account_state(solo)
    res = reactivate(solo, solo.second)
    assert res.returncode != 0 and "E-SECOND-USER" in res.stderr, res.stdout + res.stderr
    assert account_state(solo) == before
    # the rule is the database function's own, whoever calls it
    with pytest.raises(psycopg.Error, match="E-SECOND-USER"):
        solo.sql("SELECT tfai_op_set_account_active(%s, true)", [solo.second_id])
    assert account_state(solo) == before


@pytest.mark.req("SET-001")
@pytest.mark.req("SET-012")
def test_no_account_but_the_holder_of_the_memberships_can_be_reactivated_and_the_one_user_can(solo):
    res = solo.manage("tfai_account", "--email", solo.first, "--deactivate", check=False)
    assert res.returncode == 0, res.stdout + res.stderr
    # R0-shaped rows (harness): the one user holds an ACTIVE membership while no account is active (a pending company,
    # so the Owner-present backstop of ACTIVE companies does not apply)
    cid = solo.sql("SELECT gen_random_uuid()")[0][0]
    with psycopg.connect(solo.super_url()) as c:
        c.execute("INSERT INTO tfai_company (id, legal_name, workspace_state, created_by_id) VALUES "
                  "(%s, 'CO-WP00 Solo Synthetic', 'OWNER_PENDING', %s)", [cid, solo.owner_id])
        c.execute("INSERT INTO tfai_membership (company_id, user_id, role, status, identity_assurance) VALUES "
                  "(%s, %s, 'OWNER', 'ACTIVE', 'COMPANY_CREATOR')", [cid, solo.owner_id])
    assert solo.sql("SELECT count(*) FROM auth_user WHERE is_active") == [(0,)]
    before = account_state(solo)
    res = reactivate(solo, solo.second)
    assert res.returncode != 0 and "E-SECOND-USER" in res.stderr, res.stdout + res.stderr
    assert account_state(solo) == before
    # the one user's own reactivation succeeds; the former second account stays inactive
    res = reactivate(solo, solo.first)
    assert res.returncode == 0 and "REACTIVATED" in res.stdout, res.stdout + res.stderr
    assert solo.sql("SELECT id FROM auth_user WHERE is_active") == [(solo.owner_id,)]
    assert solo.sql("SELECT action FROM tfai_audit_event WHERE subject_ref = %s AND actor_kind = 'OPERATOR' "
                    "AND action LIKE 'ACCOUNT\\_%%' ORDER BY at", [f"user:{solo.owner_id}"]) == \
        [("ACCOUNT_DEACTIVATED",), ("ACCOUNT_REACTIVATED",)]
    assert solo.sql("SELECT count(*) FROM tfai_audit_event WHERE subject_ref = %s", [f"user:{solo.second_id}"]) == [(0,)]
