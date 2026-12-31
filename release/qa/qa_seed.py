"""QA run helper (release/qa/qa_run.sh): synthetic data and state checks through the product's own contract.

Every write goes through ``tfai_api_call`` as the runtime role ``tfai_app`` with the one bound identity, the same path
the Worker uses; nothing is written as the database owner. Reads for the before/after comparison use the QA owner
connection (Neon ``neondb_owner``: BYPASSRLS and pg_read_all_data), read-only.

Subcommands (connection settings from the environment, as for manage.py):
  seed   --user-id N --connection-id N --label L   one company with profile, bank account and statement mapping
  state  (owner URL in TFAI_QA_DB_URL)              counts, schema head, mode, applied migrations, tool catalogue
  setup  (owner URL in TFAI_QA_DB_URL)              the rows of the tables that hold an installation's set-up (company,
                                                    settings, compliance decisions, agents, backup key and sets): per
                                                    table the count and a hash of every row's text (rollback rehearsal)
  write  --user-id N --connection-id N --company-id N   one profile write through the contract (fence check)
  k4-state --agent UUID (owner URL in TFAI_QA_DB_URL)    a backup agent's status, its runs (tfai_bk.backup_run), the
                                                        sets it made, the staged part count and its audited refusals
                                                        (the K4 agent of docs/runbook/TFAI_K4_Backup_Setup.md, or the
                                                        local stand-in of the BACKUP phase)
  digests --company UUID [--company UUID ...]           each company's per-table row counts and content hashes
                                                        (tfai_bk.company_digest, as the Operator tfai_migrator): the
                                                        source side of the RESTORE phase's per-company comparison
  sizes  (owner URL in TFAI_QA_DB_URL)                  the size of every database of the QA project, and their sum
  intake-bind --user-id N --connection-id N --company-id UUID --agent UUID   WP-02 increment D: agent_bind through the
                                                        contract (the Inbox page's Bind button)
  intake-roots --user-id N --connection-id N --company-id UUID --inbox ID --processed ID
                                                        drive_root_request for the company's two folders (the AI
                                                        chat's tool); the agent registers them at its next run
  intake-request --user-id N --connection-id N --company-id UUID [--scope INBOX|INSTALLATION_UNASSIGNED]
                                                        intake_request (the Process Inbox button), then the Worker's
                                                        wake-up: K3's signed body (tfai_bk.intake_wake
                                                        on the tfai_backup login, as worker/src/intake.js) POSTed to the
                                                        agent's registered web app, the outcome reported to K3
  intake-state --agent UUID --company-id UUID (owner URL in TFAI_QA_DB_URL)   what the intake agent did for the
                                                        company: requests, items, receipts, export receipts, reports,
                                                        sources and refusals, as counts and codes

Everything is synthetic: names carry "Synthetic", the account identifier is the last four digits "4321".
Output: one JSON line on stdout. No secret is printed."""
import argparse
import json
import os
import re
import sys
import urllib.error
import urllib.request
from pathlib import Path

import psycopg

sys.path.insert(0, str(Path(__file__).resolve().parents[2]))  # the release tree: operations.bk_agent_client
from operations import bk_agent_client  # noqa: E402

COUNTED = ("auth_user", "tfai_company", "tfai_membership", "tfai_connection", "tfai_profile_version", "tfai_account")
# the tables of tests/test_rel_r1_previous_release.py SETUP
SETUP = ("auth_user", "tfai_company", "tfai_membership", "tfai_account", "tfai_settings_version", "tfai_profile_version",
         "tfai_compliance_event", "tfai_connection", "tfai_agent", "tfai_agent_secret", "tfai_bk.backup_key",
         "tfai_bk.backup_set")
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


def setup(_a):
    """Read-only. Counts and hashes only: a changed value shows, and no value is printed."""
    with psycopg.connect(os.environ["TFAI_QA_DB_URL"], autocommit=True) as c:
        out = {}
        for t in SETUP:
            rows, digest = c.execute(f"SELECT count(*), encode(sha256(convert_to(coalesce(string_agg(to_jsonb(x)::text, E'\\n' "
                                     f"ORDER BY to_jsonb(x)::text COLLATE \"C\"), ''), 'UTF8')), 'hex') FROM {t} x").fetchone()
            out[t] = {"rows": rows, "sha256": digest}
    print(json.dumps(out, sort_keys=True))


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


def cred_of(a):
    return {"user_id": str(a.user_id), "connection_id": str(a.connection_id)}


def field(res, key):
    return res.get(key, (res.get("result") or {}).get(key))


def drive_id(v):
    if not re.fullmatch(r"[A-Za-z0-9_-]{10,200}", v or ""):
        raise argparse.ArgumentTypeError("not a Drive folder id")
    return v


def intake_bind(a):
    res = call(cred_of(a), "agent_bind", company_id=a.company_id, agent_id=a.agent)
    print(json.dumps({"binding": field(res, "state")}))


WEBAPP_RE = re.compile(r"^https://script\.google\.com/(a/[A-Za-z0-9.-]{1,100}/)?macros/s/[A-Za-z0-9_-]{10,200}/exec$")


class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *args, **kwargs):
        return None  # the Worker does not follow Apps Script's redirect either (redirect: 'manual')


def wake(request_id):
    """FU-2 step 1 as the Worker does it (worker/src/intake.js sendWake): ask K3, POST, report. Returns the outcome and
    the HTTP status; the URL and the body are not printed."""
    e = os.environ
    with op_conn() as c:
        binding = bk_agent_client.k2_binding(c.execute("SELECT public.tfai_op_instance_binding()").fetchone()[0])
    with psycopg.connect(host=e["TFAI_DB_HOST"], port=e.get("TFAI_DB_PORT", "5432"), dbname=e["TFAI_DB_NAME"],
                         user="tfai_backup", password=e["TFAI_BACKUP_DB_PASSWORD"], autocommit=True) as c:
        q = "SELECT tfai_bk.intake_wake(%s::jsonb, %s::uuid, %s)"
        w = c.execute(q, [json.dumps(binding), request_id, None]).fetchone()[0]
        if not w.get("ok") or not (w.get("result") or {}).get("due"):
            return {"wake": "NOT_DUE", "code": w.get("code"), "reason": (w.get("result") or {}).get("reason")}
        url, body = w["result"]["url"], w["result"]["body"]
        outcome, status = "FAILED", None
        if WEBAPP_RE.match(str(url)):
            req = urllib.request.Request(url, data=json.dumps(body).encode(), method="POST",
                                         headers={"content-type": "application/json"})
            try:
                status = urllib.request.build_opener(NoRedirect).open(req, timeout=10).status
            except urllib.error.HTTPError as x:
                status = x.code
            except (urllib.error.URLError, OSError):
                status = None
            if status is not None and (200 <= status < 300 or status == 302):
                outcome = "SENT"
        c.execute(q, [json.dumps(binding), request_id, outcome])
    return {"wake": outcome, "http_status": status}


def intake_roots(a):
    cred = cred_of(a)
    out = {role: field(call(cred, "drive_root_request", company_id=a.company_id, root=role, folder_id=folder), "state")
           for role, folder in (("INBOX", a.inbox), ("PROCESSED", a.processed))}
    print(json.dumps({"root_requests": out}, sort_keys=True))


def intake_request(a):
    res = call(cred_of(a), "intake_request", company_id=a.company_id, scope=a.scope)
    rid = field(res, "request_id")
    out = {"request_id": rid, "scope": a.scope, "state": field(res, "state")}
    out.update(wake(rid))
    print(json.dumps(out, sort_keys=True))


def intake_state(a):
    """Read-only. Counts and codes; no Drive identifier, file name, URL or hash is printed."""
    with psycopg.connect(os.environ["TFAI_QA_DB_URL"], autocommit=True) as c:
        one = lambda q, *p: c.execute(q, list(p)).fetchone()
        st, url = one("SELECT status, webapp_url IS NOT NULL FROM public.tfai_agent WHERE id = %s", a.agent) or (None, False)
        binding = one("SELECT status FROM public.tfai_agent_binding WHERE agent_id = %s AND company_id = %s "
                      "ORDER BY id DESC LIMIT 1", a.agent, a.company_id)
        roots = dict(c.execute("SELECT role, count(*) FROM public.tfai_drive_root WHERE company_id = %s "
                               "AND valid_to IS NULL GROUP BY 1", [a.company_id]).fetchall())
        root_requests = [{"role": r, "state": s_, "refusal_code": rc} for r, s_, rc in c.execute(
            "SELECT role, state, refusal_code FROM public.tfai_drive_root_request WHERE company_id = %s ORDER BY seq",
            [a.company_id])]
        requests = []
        for rid, scope, state, wakes, wres, runs, seen, done, failed, err, closed in c.execute(
                "SELECT id, scope, state, wake_attempts, last_wake_result, run_count, files_seen, files_done, "
                "files_failed, last_error, closed_at IS NOT NULL FROM public.tfai_intake_request WHERE company_id = %s "
                "ORDER BY seq", [a.company_id]).fetchall():
            items = [{"kind": k, "step": sp, "state": s_, "outcome": o, "error_code": ec, "count": n}
                     for k, sp, s_, o, ec, n in c.execute(
                         "SELECT kind, step, state, outcome, error_code, count(*) FROM public.tfai_intake_item "
                         "WHERE request_id = %s GROUP BY 1, 2, 3, 4, 5 ORDER BY 1, 2, 3, 4, 5", [rid])]
            receipts = [{"kind": k, "outcome": o, "reason": r, "count": n} for k, o, r, n in c.execute(
                "SELECT kind, outcome, reason, count(*) FROM public.tfai_intake_receipt WHERE request_id = %s "
                "GROUP BY 1, 2, 3 ORDER BY 1, 2, 3", [rid])]
            reports = dict(c.execute("SELECT code, count(*) FROM public.tfai_intake_report WHERE request_id = %s "
                                     "GROUP BY 1 ORDER BY 1", [rid]).fetchall())
            requests.append({"request_id": str(rid), "scope": scope, "state": state, "closed": closed,
                             "wake_attempts": wakes, "last_wake_result": wres, "run_count": runs, "files_seen": seen,
                             "files_done": done, "files_failed": failed, "last_error": err, "items": items,
                             "receipts": receipts, "reports": reports})
        exports = dict(c.execute("SELECT kind, count(*) FROM public.tfai_native_export_receipt WHERE company_id = %s "
                                 "GROUP BY 1 ORDER BY 1", [a.company_id]).fetchall())
        # by integrity state and evidence class: a rejection leaves a REJECTED source with its reason (FU-2), so
        # "nothing registered" means no source in any other state (D-17)
        sources = dict(c.execute("SELECT integrity_state || '/' || coalesce(evidence_class, '-'), count(*) "
                                 "FROM public.tfai_source_record WHERE company_id = %s AND inbox_file_id IS NOT NULL "
                                 "GROUP BY 1", [a.company_id]).fetchall())
        rejected = dict(c.execute("SELECT coalesce(integrity_reason, '-'), count(*) FROM public.tfai_source_record "
                                  "WHERE company_id = %s AND inbox_file_id IS NOT NULL AND integrity_state = 'REJECTED' "
                                  "GROUP BY 1", [a.company_id]).fetchall())
        refusals = dict(c.execute(
            "SELECT detail ->> 'code', count(*) FROM public.tfai_audit_event WHERE action = 'AGENT_REFUSED' "
            "AND subject_ref = %s GROUP BY 1 ORDER BY 1", ["agent:" + a.agent]).fetchall())
        data_class = one("SELECT data_class FROM public.tfai_instance WHERE id = 1")[0]
        # R1A2-REV-008 (WP-02 D-19): what an ordinary company keeps before real-data admission, as counts only
        kept = {
            "intake_receipts": one("SELECT count(*) FROM public.tfai_intake_receipt WHERE company_id = %s",
                                   a.company_id)[0],
            "native_sources": one("SELECT count(*) FROM public.tfai_native_source WHERE company_id = %s", a.company_id)[0],
            "item_names": one("SELECT count(*) FROM public.tfai_intake_item i JOIN public.tfai_intake_request q "
                              "ON q.id = i.request_id WHERE q.company_id = %s AND i.name <> ''", a.company_id)[0],
            "report_names_or_detail": one(
                "SELECT count(*) FROM public.tfai_intake_report r JOIN public.tfai_intake_request q ON q.id = r.request_id "
                "WHERE q.company_id = %s AND (r.name <> '' OR r.detail <> '{}'::jsonb)", a.company_id)[0],
            "refusal_detail_other_keys": one(
                "SELECT count(*) FROM public.tfai_audit_event WHERE action = 'AGENT_REFUSED' AND subject_ref = %s "
                "AND EXISTS (SELECT 1 FROM jsonb_object_keys(detail) k WHERE k NOT IN ('code', 'method'))",
                "agent:" + a.agent)[0]}
    print(json.dumps({"agent": {"status": st, "webapp_url_registered": bool(url)},
                      "binding": binding[0] if binding else None, "roots": roots, "root_requests": root_requests,
                      "requests": requests, "export_receipts": exports, "sources": sources,
                      "rejected_sources": rejected, "refusals": refusals, "kept": kept,
                      "data_class": data_class}, sort_keys=True, default=str))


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
    sub.add_parser("setup")
    w = sub.add_parser("write")
    w.add_argument("--user-id", required=True)
    w.add_argument("--connection-id", required=True)
    w.add_argument("--company-id", required=True)
    k = sub.add_parser("k4-state")
    k.add_argument("--agent", required=True)
    d = sub.add_parser("digests")
    d.add_argument("--company", action="append", required=True)
    sub.add_parser("sizes")
    ib = sub.add_parser("intake-bind")
    iro = sub.add_parser("intake-roots")
    ir = sub.add_parser("intake-request")
    for x in (ib, iro, ir):
        x.add_argument("--user-id", required=True)
        x.add_argument("--connection-id", required=True)
        x.add_argument("--company-id", required=True)
    ib.add_argument("--agent", required=True)
    iro.add_argument("--inbox", required=True, type=drive_id)
    iro.add_argument("--processed", required=True, type=drive_id)
    ir.add_argument("--scope", default="INBOX", choices=["INBOX", "INSTALLATION_UNASSIGNED"])
    ist = sub.add_parser("intake-state")
    ist.add_argument("--agent", required=True)
    ist.add_argument("--company-id", required=True)
    a = p.parse_args()
    {"seed": seed, "state": state, "setup": setup, "write": write, "k4-state": k4_state, "digests": digests, "sizes": sizes,
     "intake-bind": intake_bind, "intake-roots": intake_roots, "intake-request": intake_request, "intake-state": intake_state}[a.cmd](a)


if __name__ == "__main__":
    main()
