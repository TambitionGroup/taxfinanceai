"""QA run helper (release/qa/qa_run.sh): synthetic data and state checks through the product's own contract.

Every write goes through ``tfai_api_call`` as the runtime role ``tfai_app`` with the one bound identity, the same path
the Worker uses; nothing is written as the database owner. Reads for the before/after comparison use the QA owner
connection (Neon ``neondb_owner``: BYPASSRLS and pg_read_all_data), read-only.

Subcommands (connection settings from the environment, as for manage.py):
  seed   --user-id N --connection-id N --label L   one company with profile, bank account and statement mapping
  state  (owner URL in TFAI_QA_DB_URL)              counts, schema head, mode, applied migrations, tool catalogue
  write  --user-id N --connection-id N --company-id N   one profile write through the contract (fence check)
  k4-state --agent UUID (owner URL in TFAI_QA_DB_URL)    a backup agent's status, its runs (tfai_bk.backup_run), the
                                                        sets it made, the staged part count and its audited refusals
                                                        (the K4 agent of docs/runbook/TFAI_K4_Backup_Setup.md, or the
                                                        local stand-in of the BACKUP phase)
  digests --company UUID [--company UUID ...]           each company's per-table row counts and content hashes
                                                        (tfai_bk.company_digest, as the Operator tfai_migrator): the
                                                        source side of the RESTORE phase's per-company comparison
  sizes  (owner URL in TFAI_QA_DB_URL)                  the size of every database of the QA project, and their sum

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


def op_conn():
    """The Operator login (tfai_migrator), which holds EXECUTE on tfai_bk.company_digest (WP-09a)."""
    e = os.environ
    return psycopg.connect(host=e["TFAI_DB_HOST"], port=e.get("TFAI_DB_PORT", "5432"), dbname=e["TFAI_DB_NAME"],
                           user="tfai_migrator", password=e["TFAI_OPERATOR_DB_PASSWORD"], autocommit=True)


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


def k4_state(a):
    """Read-only. No hash, key, manifest text or Drive identifier is printed: outcomes, times, counts and codes."""
    with psycopg.connect(os.environ["TFAI_QA_DB_URL"], autocommit=True) as c:
        row = c.execute("SELECT status, backup_authority, registered_at, revoked_at FROM public.tfai_agent WHERE id = %s",
                        [a.agent]).fetchone()
        if row is None:
            sys.exit("QA_K4_FAILED: the agent is not registered in this database")
        agent = {"status": row[0], "backup_authority": row[1], "registered_at": row[2].isoformat(),
                 "revoked_at": row[3].isoformat() if row[3] else None}
        runs = [{"run_no": n, "at": at.isoformat(), "outcome": o, "set_id": str(s) if s else None,
                 "code": d.get("code"), "method": d.get("method")}
                for n, at, o, s, d in c.execute(
                    "SELECT run_no, at, outcome, set_id, detail FROM tfai_bk.backup_run WHERE agent_id = %s "
                    "ORDER BY run_no", [a.agent])]
        sets = [{"set_id": str(s), "state": st, "parts": n, "cipher_bytes": b, "created_at": ca.isoformat(),
                 "completed_at": co.isoformat() if co else None, "released_at": rl.isoformat() if rl else None,
                 "drive_verified": dv is not None, "pruned": pr is not None}
                for s, st, n, b, ca, co, rl, dv, pr in c.execute(
                    "SELECT set_id, state, (manifest ->> 'part_count')::int, cipher_bytes, "
                    "created_at, completed_at, released_at, drive_verified_at, pruned_at FROM tfai_bk.backup_set "
                    "WHERE agent_id = %s ORDER BY created_at", [a.agent])]
        staged_parts = c.execute("SELECT count(*) FROM tfai_bk.backup_part").fetchone()[0]
        after_revoke = c.execute("SELECT count(*) FROM tfai_bk.backup_run r JOIN public.tfai_agent a ON a.id = r.agent_id "
                                 "WHERE a.id = %s AND r.at > a.revoked_at", [a.agent]).fetchone()[0]
        refusals = dict(c.execute(
            "SELECT detail ->> 'code', count(*) FROM public.tfai_audit_event WHERE action = 'AGENT_REFUSED' "
            "AND subject_ref = %s GROUP BY 1 ORDER BY 1", ["agent:" + a.agent]).fetchall())
    print(json.dumps({"agent": agent, "runs": runs, "sets": sets, "staged_parts": staged_parts,
                      "runs_after_revoke": after_revoke, "refusals": refusals}, sort_keys=True))


def digests(a):
    """Read-only. Printed into the run directory only: the summary carries the comparison's outcome, not the hashes."""
    with op_conn() as c:
        out = {cid: c.execute("SELECT tfai_bk.company_digest(%s::uuid)", [cid]).fetchone()[0] for cid in a.company}
    print(json.dumps(out, sort_keys=True))


def sizes(_a):
    """Read-only: every database the owner can connect to (Neon's storage limit is per project, BDR §6)."""
    with psycopg.connect(os.environ["TFAI_QA_DB_URL"], autocommit=True) as c:
        dbs = dict(c.execute("SELECT datname, pg_database_size(datname) FROM pg_database WHERE datallowconn "
                             "ORDER BY datname").fetchall())
    print(json.dumps({"databases": dbs, "total_bytes": sum(dbs.values())}, sort_keys=True))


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
    k = sub.add_parser("k4-state")
    k.add_argument("--agent", required=True)
    d = sub.add_parser("digests")
    d.add_argument("--company", action="append", required=True)
    sub.add_parser("sizes")
    a = p.parse_args()
    {"seed": seed, "state": state, "write": write, "k4-state": k4_state, "digests": digests, "sizes": sizes}[a.cmd](a)


if __name__ == "__main__":
    main()
