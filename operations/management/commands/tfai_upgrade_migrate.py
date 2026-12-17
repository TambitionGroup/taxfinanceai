"""Operator CLI (FSD 1.0 FU-14 §17; OPS-002, OPS-007; release/upgrade.md): apply every pending migration in ONE
transaction.

``release/upgrade.sh`` calls this after the fence is on and the pre-upgrade backup is verified. All pending
migrations run inside one transaction on the Operator connection (PostgreSQL DDL is transactional and no migration
of this repository is non-atomic), so an error or an interruption leaves the database exactly as it was: no
migration is half-applied and ``django_migrations`` is unchanged. The command refuses while the instance is not in
MAINTENANCE.

``--state`` prints the applied migrations and the schema head as JSON (``release/rollback.sh`` compares them with
the state recorded before the upgrade).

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

    def handle(self, *args, **opts):
        alias = operator_alias()
        if opts["state"]:
            self.stdout.write(json.dumps(applied_state(alias), sort_keys=True))
            return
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
