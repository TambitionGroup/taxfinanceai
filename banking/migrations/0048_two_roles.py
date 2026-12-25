"""TFAI-DEC-R1C-001, Owner order of 2026-12-25: two kinds of users, the Owner (the CPA) and one client per company; the acceptance of the
Inbox files, the to-dos of the client, the marks on invoices and on the reports of the ledger, the monthly limit, the work of the agent for
the client, the checks of a whole fiscal year, the notifications on the devices of the users, the lock of a fiscal year, and the
invoices that arrive by e-mail.
Reversible while no client, to-do or decision exists."""
from pathlib import Path

from django.db import migrations

BASE = (Path(__file__).resolve().parent.parent / "sql" / "two_role_base.sql").read_text(encoding="utf-8")
INBOX = (Path(__file__).resolve().parent.parent / "sql" / "two_role_inbox.sql").read_text(encoding="utf-8")
RUN = (Path(__file__).resolve().parent.parent / "sql" / "two_role_run.sql").read_text(encoding="utf-8")
LEDGER = (Path(__file__).resolve().parent.parent / "sql" / "two_role_ledger.sql").read_text(encoding="utf-8")
CHECK = (Path(__file__).resolve().parent.parent / "sql" / "two_role_check.sql").read_text(encoding="utf-8")
PUSH = (Path(__file__).resolve().parent.parent / "sql" / "two_role_push.sql").read_text(encoding="utf-8")
LOCK = (Path(__file__).resolve().parent.parent / "sql" / "two_role_lock.sql").read_text(encoding="utf-8")
MAIL = (Path(__file__).resolve().parent.parent / "sql" / "two_role_mail.sql").read_text(encoding="utf-8")
CALL = (Path(__file__).resolve().parent.parent / "sql" / "two_role_call.sql").read_text(encoding="utf-8")
OUT = (Path(__file__).resolve().parent.parent / "sql" / "two_role_out.sql").read_text(encoding="utf-8")
CALL_REVERSE = (Path(__file__).resolve().parent.parent / "sql" / "two_role_call_reverse.sql").read_text(encoding="utf-8")
REVERSE = (Path(__file__).resolve().parent.parent / "sql" / "two_role_reverse.sql").read_text(encoding="utf-8")


class Migration(migrations.Migration):
    dependencies = [("banking", "0047_payroll_fiscal"), ("tenancy", "0015_two_roles")]
    operations = [migrations.RunSQL(sql=[BASE, MAIL, INBOX, RUN, LEDGER, CHECK, PUSH, LOCK, CALL, OUT], reverse_sql=[CALL_REVERSE, REVERSE])]
