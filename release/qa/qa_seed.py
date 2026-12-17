"""QA run helper (release/qa/qa_run.sh): synthetic data and state checks through the product's own contract.

Every write goes through ``tfai_api_call`` as the runtime role ``tfai_app`` with the one bound identity, the same path
the Worker uses; nothing is written as the database owner. Reads for the before/after comparison use the QA owner
connection (Neon ``neondb_owner``: BYPASSRLS and pg_read_all_data), read-only.

Subcommands (connection settings from the environment, as for manage.py):
  seed   --user-id N --connection-id N --label L   one company with profile, bank account and statement mapping
  state  (owner URL in TFAI_QA_DB_URL)              counts, schema head, mode, applied migrations, tool catalogue
  write  --user-id N --connection-id N --company-id N   one profile write through the contract (fence check)

Everything is synthetic: names carry "Synthetic", the account identifier is the last four digits "4321".
Output: one JSON line on stdout. No secret is printed."""
import argparse
import json
import os
import sys

import psycopg

COUNTED = ("auth_user", "tfai_company", "tfai_membership", "tfai_connection", "tfai_profile_version", "tfai_account")
REMOVED_TOOLS = ("member_invite", "invitation_accept", "membership_change", "member_list", "company_create_client",
                 "provider_policy_get", "provider_policy_set",
                 "settings_change_propose", "settings_change_decide")  # WP-01: one user confirms the settings version
BANK_MAP = {"date_column": "date", "date_format": "%Y-%m-%d", "description_column": "description",
            "amount_column": "amount", "positive_is": "CREDIT", "external_ref_column": "ref"}


def app_conn():
    e = os.environ
    return psycopg.connect(host=e["TFAI_DB_HOST"], port=e.get("TFAI_DB_PORT", "5432"), dbname=e["TFAI_DB_NAME"],
                           user="tfai_app", password=e["TFAI_DB_PASSWORD"], autocommit=True)


def call(cred, tool, **inp):
    with app_conn() as c:
        res = c.execute("SELECT tfai_api_call(%s, %s::jsonb, %s::jsonb)",
                        [tool, json.dumps(cred), json.dumps(inp)]).fetchone()[0]
    if not res.get("ok"):
        sys.exit(f"QA_SEED_FAILED tool={tool} code={res.get('code')}")
    return res


def seed(a):
    cred = {"user_id": str(a.user_id), "connection_id": str(a.connection_id)}
    cid = call(cred, "company_create", legal_name=f"CO-QA{a.label.upper()} Synthetic")["company_id"]
    call(cred, "profile_set", company_id=cid, fiscal_year_end="12-31", fiscal_period_start="2026-01-01",
         functional_currency="CAD")
    acct = call(cred, "account_register", company_id=cid, kind="BANK", currency="CAD", institution="Synthetic Bank",
                display_name="Chequing", identifier="4321")["account_id"]
    smap = call(cred, "mapping_create", company_id=cid, kind="STATEMENT", spec=BANK_MAP)["mapping_id"]
    print(json.dumps({"company_id": cid, "account_id": acct, "mapping_id": smap}))


def state(_a):
    with psycopg.connect(os.environ["TFAI_QA_DB_URL"], autocommit=True) as c:
        counts = {t: c.execute(f"SELECT count(*) FROM public.{t}").fetchone()[0] for t in COUNTED}
        head, mode, data_class = c.execute(
            "SELECT schema_head, mode, data_class FROM public.tfai_instance WHERE id = 1").fetchone()
        applied = c.execute("SELECT count(*) FROM public.django_migrations").fetchone()[0]
        roles = [r[0] for r in c.execute("SELECT DISTINCT role FROM public.tfai_membership ORDER BY 1")]
        removed = c.execute("SELECT count(*) FROM public.tfai_tool WHERE name = ANY(%s)", [list(REMOVED_TOOLS)]).fetchone()[0]
        upgraded = c.execute("SELECT count(*) FROM public.tfai_audit_event WHERE action = 'UPGRADE_MIGRATED'").fetchone()[0]
        # a migration still running or an aborted one still being rolled back (the interruption phase waits for 0)
        migrator = c.execute("SELECT count(*) FROM pg_stat_activity WHERE datname = current_database() "
                             "AND usename = 'tfai_migrator'").fetchone()[0]
    print(json.dumps({"counts": counts, "schema_head": head, "mode": mode, "data_class": data_class,
                      "applied_migrations": applied, "membership_roles": roles, "removed_tools_present": removed,
                      "upgrade_audit_events": upgraded, "migrator_sessions": migrator}, sort_keys=True))


def write(a):
    cred = {"user_id": str(a.user_id), "connection_id": str(a.connection_id)}
    with app_conn() as c:
        res = c.execute("SELECT tfai_api_call('profile_set', %s::jsonb, %s::jsonb)",
                        [json.dumps(cred), json.dumps({"company_id": a.company_id, "fiscal_year_end": "12-31",
                                                       "fiscal_period_start": "2026-02-01",
                                                       "functional_currency": "CAD"})]).fetchone()[0]
    print(json.dumps({"ok": bool(res.get("ok")), "code": res.get("code")}))


def main():
    p = argparse.ArgumentParser()
    sub = p.add_subparsers(dest="cmd", required=True)
    s = sub.add_parser("seed")
    s.add_argument("--user-id", required=True)
    s.add_argument("--connection-id", required=True)
    s.add_argument("--label", required=True)
    sub.add_parser("state")
    w = sub.add_parser("write")
    w.add_argument("--user-id", required=True)
    w.add_argument("--connection-id", required=True)
    w.add_argument("--company-id", required=True)
    a = p.parse_args()
    {"seed": seed, "state": state, "write": write}[a.cmd](a)


if __name__ == "__main__":
    main()
