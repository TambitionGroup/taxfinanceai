"""Operator CLI (FSD 1.0 FU-14 §17; OPS-002, OPS-007; release/upgrade.md): apply every pending migration in ONE
transaction.

``release/upgrade.sh`` calls this after the fence is on and the pre-upgrade backup is verified. All pending
migrations run inside one transaction on the Operator connection (PostgreSQL DDL is transactional and no migration
of this repository is non-atomic), so an error or an interruption leaves the database exactly as it was: no
migration is half-applied and ``django_migrations`` is unchanged. The command refuses while the instance is not in
MAINTENANCE.

``--state`` prints the applied migrations and the schema head as JSON (``release/rollback.sh`` compares them with
the state recorded before the upgrade).

Two read-only checks (REL-R1-REV-007, REL-R1-REV-008; release/upgrade.md P-3, P-7), each in a READ ONLY transaction
that is rolled back, printing counts only, never a name or a value:

* ``--users``, as ``tfai_svc`` on the Operator connection (no backup role needed, so ``release/upgrade.sh`` runs it at
  PREFLIGHT, before anything is written): refuses with ``E-SECOND-USER`` when more than one account is active or holds
  an active membership (P-3), and with ``E-UPGRADE-INVENTORY`` when ``tfai_svc`` cannot read those tables whole.
* ``--inventory``, through the backup reading role (``TFAI_BACKUP_DB_URL``; R0's company tables give ``tfai_svc`` no
  policy, so only a role that row security does not limit sees every company's rows): the same account check, the
  companies, the setup rows and the rows of every business table (documents, statements, ledger exports, records,
  events, proposals, working papers, exports, tasks). With ``--expect-companies N`` it refuses with
  ``E-UPGRADE-NOT-EMPTY`` unless there are exactly N companies and no business row: the check of an installation meant
  to hold no Owner data. ``release/upgrade.sh`` runs it after ROLES, before the fence (INVENTORY), and again under the
  fence after BACKUP (FENCED_INVENTORY).

``--fingerprint`` (REL-R1-VER-004; release/upgrade.md P-8), through the same backup reading role in a READ ONLY
transaction: an md5 digest of the rows of every setup, binding and business table (the companies and their profiles,
accounts, memberships and settings; the instance and deployment binding; every listed business table), one per table
and one over all, never a value. ``release/upgrade.sh`` takes it under the fence before and after the Owner makes the
retained branch (RESTORE_POINT), and stops before the migration if it changed.

Test seam (disposable ``tfai_test_*`` databases only, ignored elsewhere): ``TFAI_UPGRADE_FAULT=fail_after:<app>.<name>``
raises after that migration is applied inside the transaction; ``hang_after:<app>.<name>`` writes
``UPGRADE_HANGING`` and waits inside the open transaction so that a test can kill the process."""
import json
import os
import sys
import time

from django.core.management import call_command
from django.core.management.base import BaseCommand, CommandError
from django.db import connections, transaction
from django.db.migrations.executor import MigrationExecutor

from tenancy.operator import operator_alias, operator_audit


def applied_state(alias):
    with connections[alias].cursor() as cur:
        cur.execute("SELECT app, name FROM django_migrations ORDER BY app, name")
        applied = [f"{a}.{n}" for a, n in cur.fetchall()]
        cur.execute("SELECT schema_head, mode FROM tfai_instance WHERE id = 1")
        row = cur.fetchone()
    return {"applied": applied, "schema_head": row[0] if row else None, "mode": row[1] if row else None}


# The R0 tables (tag v0.1.0-phase1) and the later ones that hold an Owner's documents, financial records or work. A
# table missing from the database is skipped (an older schema); every listed table that exists is counted.
BUSINESS_TABLES = (
    "tfai_source_batch", "tfai_source_record", "tfai_source_text", "tfai_verification_receipt", "tfai_custody_binding",
    "tfai_custody_observation", "tfai_statement", "tfai_txn_line", "tfai_ledger_snapshot", "tfai_ledger_row",
    "tfai_manual_record", "tfai_manual_match", "tfai_economic_event", "tfai_event_member", "tfai_proposal",
    "tfai_proposal_version", "tfai_posting_attestation", "tfai_readback", "tfai_workpaper", "tfai_workpaper_line",
    "tfai_invoice_of_record", "tfai_invoice_delivery", "tfai_export", "tfai_export_item", "tfai_export_entry",
    "tfai_delivery_attestation", "tfai_cpa_conclusion", "tfai_task", "tfai_task_run",
    # R1a and R1b part 1
    "tfai_native_source", "tfai_source_derived", "tfai_extraction_record", "tfai_extracted_value", "tfai_opening_baseline",
    "tfai_recon_run", "tfai_recon_item", "tfai_ledger_report", "tfai_ledger_report_line", "tfai_ledger_detail_line",
    "tfai_ledger_aging_line", "tfai_supplier_document", "tfai_reference_document", "tfai_cpa_adjustment",
    # R1b update 3: PR #84 and WP-12, WP-14, WP-13, WP-17, WP-18, WP-11; not the event log, which an upgrade can add to
    "tfai_second_reading", "tfai_output", "tfai_requirement",
    "tfai_employee", "tfai_employee_version", "tfai_payroll_setting", "tfai_payroll_pack_use", "tfai_pay_period",
    "tfai_timesheet", "tfai_timesheet_reading", "tfai_pay_amount", "tfai_pay_opening", "tfai_pay_line",
    "tfai_payroll_payment", "tfai_payroll_proposal",
    "tfai_customer_invoice", "tfai_invoice_setting", "tfai_invoice_answer", "tfai_invoice_run",
    "tfai_cost_setting", "tfai_mileage_report",
    "tfai_gst_method", "tfai_gst_return", "tfai_gst_event",
    "tfai_deadline", "tfai_deadline_change", "tfai_calendar_setting", "tfai_todo_link",
    "tfai_register_entry", "tfai_cpa_package",
    # R1b update 5: WP-07
    "tfai_work_task", "tfai_work_checkpoint", "tfai_work_object", "tfai_work_operation", "tfai_work_call",
    # TFAI-DEC-R1C-001: the clients, their files, to-dos and marks; not the notifications of a device
    "tfai_client", "tfai_client_use", "tfai_client_todo", "tfai_client_mail", "tfai_client_share", "tfai_client_delivery", "tfai_client_copy",
    "tfai_inbox_file", "tfai_inbox_folder", "tfai_mail_message", "tfai_mail_box", "tfai_office_area", "tfai_year_lock", "tfai_invoice_mark", "tfai_ledger_mark", "tfai_year_check")
SETUP_TABLES = ("tfai_membership", "tfai_account")
# the P-3 check as tfai_svc needs these two tables whole: row security off, or a permissive policy for tfai_svc (or
# PUBLIC) that reads every row, and no restrictive policy that applies to it
USER_TABLES = ("auth_user", "tfai_membership")
RLS_GAPS = """
SELECT c.relname FROM pg_class c
 WHERE c.relnamespace = 'public'::regnamespace AND c.relname = ANY(%s) AND c.relrowsecurity
   AND (NOT EXISTS (SELECT 1 FROM pg_policy p WHERE p.polrelid = c.oid AND p.polpermissive AND p.polcmd IN ('*', 'r')
                     AND (0 = ANY(p.polroles) OR 'tfai_svc'::regrole::oid = ANY(p.polroles))
                     AND pg_get_expr(p.polqual, p.polrelid) = 'true')
        OR EXISTS (SELECT 1 FROM pg_policy p WHERE p.polrelid = c.oid AND NOT p.polpermissive AND p.polcmd IN ('*', 'r')
                     AND (0 = ANY(p.polroles) OR 'tfai_svc'::regrole::oid = ANY(p.polroles))))
 ORDER BY 1
"""
# the row count of each named public table, by one constant statement (the names are quoted with %I on the server)
COUNT_SQL = ("SELECT t, (xpath('/row/c/text()', query_to_xml(format('SELECT count(*) AS c FROM public.%%I', t), "
             "false, true, '')))[1]::text::bigint FROM unnest(%s::text[]) AS t")
# REL-R1-VER-004: the tables whose rows make the restore point: setup and binding (by name or prefix) and business
FINGERPRINT_TABLES = ("auth_user", "tfai_instance", "tfai_deployment", "tfai_account", "tfai_membership",
                      "tfai_profile_version", "tfai_ledger_designation", "tfai_csv_mapping", "tfai_drive_root",
                      "tfai_provider_policy", "tfai_settings_change_request", "tfai_template_activation")
FINGERPRINT_PREFIXES = ("tfai_company", "tfai_skill_")
# the row digest of each named public table, by one constant statement (rows in a fixed order; the names are quoted
# with %I on the server)
DIGEST_SQL = ("SELECT t, (xpath('/row/c/text()', query_to_xml(format("
              "'SELECT md5(coalesce(string_agg(x::text, chr(10) ORDER BY x::text), chr(32))) AS c FROM public.%%I x', "
              "t), false, true, '')))[1]::text FROM unnest(%s::text[]) AS t")
USERS_SQL = ("SELECT (SELECT count(*) FROM public.auth_user WHERE is_active AND username NOT LIKE ALL ('{client:%,cpa:%}')), "
             "(SELECT count(DISTINCT m.user_id) FROM public.tfai_membership m JOIN public.auth_user u ON u.id = m.user_id "
             "WHERE m.status = 'ACTIVE' AND u.username NOT LIKE ALL ('{client:%,cpa:%}'))")


def _second_user(active, members):
    if active > 1 or members > 1:
        return (f"E-SECOND-USER: {members} accounts hold ACTIVE memberships and {active} accounts are active; one user "
                "per installation (FSD 1.0 FU-35). Revoke the other memberships and deactivate those accounts first "
                "(release/upgrade.md P-3). Nothing was changed")
    return None


def users(alias):
    """P-3 before anything is written (no backup role needed): as tfai_svc in a READ ONLY transaction rolled back."""
    with transaction.atomic(using=alias):
        with connections[alias].cursor() as cur:
            cur.execute("SET TRANSACTION READ ONLY")
            cur.execute("SET LOCAL ROLE tfai_svc")
            cur.execute(RLS_GAPS, [list(USER_TABLES)])
            gaps = [r[0] for r in cur.fetchall()]
            active = members = None
            if not gaps:
                cur.execute(USERS_SQL)
                active, members = cur.fetchone()
        transaction.set_rollback(True, using=alias)
    report = {"users_active": active, "member_users_active": members, "uncountable": gaps}
    error = (f"E-UPGRADE-INVENTORY: these tables cannot be read completely as tfai_svc: {', '.join(gaps)}" if gaps
             else _second_user(active, members))
    report["result"] = error.split(":", 1)[0] if error else "OK"
    return report, error


def inventory(expect_companies=None):
    """Read-only counts (no names, no values) through the backup reading role, which row security does not limit
    (operations/backup.py: a superuser, a BYPASSRLS login or the Operator login through tfai_bk_owner); returns
    (report, error or None)."""
    from operations.backup import BackupError, backup_db_url, read_as_backup_owner
    import psycopg
    try:
        with psycopg.connect(backup_db_url()) as db:
            db.execute("SET TRANSACTION READ ONLY")
            read_as_backup_owner(db)
            whole = db.execute("SELECT rolsuper OR rolbypassrls FROM pg_roles WHERE rolname = current_user").fetchone()[0]
            if not whole:
                raise BackupError("E-UPGRADE-INVENTORY: the backup reading role does not bypass row security")
            listed = ("tfai_company",) + SETUP_TABLES + BUSINESS_TABLES
            present = {r[0] for r in db.execute(
                "SELECT relname FROM pg_class WHERE relnamespace = 'public'::regnamespace AND relkind IN ('r', 'p') "
                "AND relname = ANY(%s)", [list(listed)]).fetchall()}
            active, members = db.execute(USERS_SQL).fetchone()
            counts = dict(db.execute(COUNT_SQL, [[t for t in listed if t in present]]).fetchall())
            db.rollback()
    except (BackupError, psycopg.Error) as e:
        msg = str(e).strip().splitlines()[0] if str(e).strip() else type(e).__name__
        return {"result": "E-UPGRADE-INVENTORY"}, (msg if msg.startswith("E-") else f"E-UPGRADE-INVENTORY: {msg}")
    business = {t: counts[t] for t in BUSINESS_TABLES if t in counts}
    report = {"users_active": active, "member_users_active": members, "companies": counts.get("tfai_company"),
              "setup_rows": {t: counts[t] for t in SETUP_TABLES if t in counts}, "business_rows": business,
              "business_rows_total": sum(business.values()), "expect_companies": expect_companies}
    error = _second_user(active, members)
    if not error and expect_companies is not None and (report["companies"] != expect_companies
                                                       or report["business_rows_total"]):
        error = (f"E-UPGRADE-NOT-EMPTY: {report['companies']} companies (expected {expect_companies}) and "
                 f"{report['business_rows_total']} business rows (expected 0); the installation holds data the "
                 "no-data plan does not cover (release/upgrade.md P-7). Nothing was changed")
    report["result"] = error.split(":", 1)[0] if error else "OK"
    return report, error


def fingerprint():
    """The restore-point digest (REL-R1-VER-004): one md5 per setup, binding and business table and one over all,
    through the backup reading role in a READ ONLY transaction; returns (report, error or None)."""
    from operations.backup import BackupError, backup_db_url, read_as_backup_owner
    import hashlib
    import psycopg
    try:
        with psycopg.connect(backup_db_url()) as db:
            db.execute("SET TRANSACTION READ ONLY")
            read_as_backup_owner(db)
            whole = db.execute("SELECT rolsuper OR rolbypassrls FROM pg_roles WHERE rolname = current_user").fetchone()[0]
            if not whole:
                raise BackupError("E-UPGRADE-INVENTORY: the backup reading role does not bypass row security")
            present = [r[0] for r in db.execute(
                "SELECT relname FROM pg_class WHERE relnamespace = 'public'::regnamespace AND relkind IN ('r', 'p') "
                "ORDER BY relname").fetchall()]
            wanted = sorted(t for t in present if t in FINGERPRINT_TABLES or t in BUSINESS_TABLES or t in SETUP_TABLES
                            or t.startswith(FINGERPRINT_PREFIXES))
            tables = dict(db.execute(DIGEST_SQL, [wanted]).fetchall())
            db.rollback()
    except (BackupError, psycopg.Error) as e:
        msg = str(e).strip().splitlines()[0] if str(e).strip() else type(e).__name__
        return {"result": "E-UPGRADE-INVENTORY"}, (msg if msg.startswith("E-") else f"E-UPGRADE-INVENTORY: {msg}")
    digest = hashlib.sha256(json.dumps(tables, sort_keys=True).encode()).hexdigest()
    return {"tables": tables, "digest": digest, "result": "OK"}, None


def _fault(alias):
    spec = os.environ.get("TFAI_UPGRADE_FAULT", "")
    if not spec or not connections[alias].settings_dict["NAME"].startswith("tfai_test_"):
        return None
    kind, _, target = spec.partition(":")
    return kind, target


class Command(BaseCommand):
    help = "Apply every pending migration in one transaction (Operator CLI; run by release/upgrade.sh)."

    def add_arguments(self, parser):
        parser.add_argument("--state", action="store_true", help="print the applied migrations and schema head")
        parser.add_argument("--users", action="store_true",
                            help="read-only, as tfai_svc: one active account (P-3)")
        parser.add_argument("--inventory", action="store_true",
                            help="read-only, through the backup reading role: active accounts, companies and "
                                 "business-table row counts (P-3, P-7)")
        parser.add_argument("--fingerprint", action="store_true",
                            help="read-only, through the backup reading role: the restore-point digest of the setup, "
                                 "binding and business tables (REL-R1-VER-004)")
        parser.add_argument("--expect-companies", type=int, default=None,
                            help="with --inventory: refuse unless exactly this many companies and no business row")

    def handle(self, *args, **opts):
        alias = operator_alias()
        if opts["state"]:
            self.stdout.write(json.dumps(applied_state(alias), sort_keys=True))
            return
        if opts["users"] or opts["inventory"] or opts["fingerprint"]:
            report, error = (users(alias) if opts["users"] else fingerprint() if opts["fingerprint"]
                             else inventory(opts["expect_companies"]))
            self.stdout.write(json.dumps(report, sort_keys=True))
            if error:
                raise CommandError(error)
            return
        if opts["expect_companies"] is not None:
            raise CommandError("--expect-companies goes with --inventory")
        before = applied_state(alias)
        if before["mode"] != "MAINTENANCE":
            raise CommandError(f"E-NOT-MAINTENANCE: instance mode is {before['mode']}; release/upgrade.sh turns the "
                               "fence on first")
        executor = MigrationExecutor(connections[alias])
        plan = executor.migration_plan(executor.loader.graph.leaf_nodes())
        pending = [f"{m.app_label}.{m.name}" for m, backwards in plan if not backwards]
        if not pending:
            self.stdout.write("UPGRADE_NOTHING_PENDING")
            return
        fault = _fault(alias)

        hooked = []
        if fault:
            from django.db.migrations import executor as ex_mod
            original = ex_mod.MigrationExecutor.record_migration

            def record_and_maybe_fault(this, migration):
                original(this, migration)
                if f"{migration.app_label}.{migration.name}" == fault[1]:
                    if fault[0] == "fail_after":
                        raise CommandError(f"E-UPGRADE-INJECTED: fault after {fault[1]}")
                    if fault[0] == "hang_after":
                        sys.stdout.write("UPGRADE_HANGING\n")
                        sys.stdout.flush()
                        while True:
                            time.sleep(1)
            ex_mod.MigrationExecutor.record_migration = record_and_maybe_fault
            hooked.append((ex_mod.MigrationExecutor, original))
        try:
            with transaction.atomic(using=alias):
                call_command("migrate", database=alias, interactive=False, verbosity=0)
                after = applied_state(alias)
                operator_audit(alias, "UPGRADE_MIGRATED", "instance:1",
                               json.dumps({"applied": pending, "schema_head_before": before["schema_head"],
                                           "schema_head_after": after["schema_head"]}))
        except CommandError:
            raise
        except Exception as e:  # every migration of the plan is rolled back with the transaction
            raise CommandError(f"E-UPGRADE-ROLLED-BACK: {type(e).__name__}: {e}") from None
        finally:
            for cls, original in hooked:
                cls.record_migration = original
        self.stdout.write(f"UPGRADE_MIGRATED {len(pending)} migration(s); schema head "
                          f"{before['schema_head']} -> {after['schema_head']}")
        for name in pending:
            self.stdout.write(f"  {name}")
