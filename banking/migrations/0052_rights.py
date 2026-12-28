"""TFAI-DEC-NEXT-002, step 3 of the next version (TFAI-NVR-002: OD-120, OD-164 to OD-167; the requirements stand in rights_base.sql).
Three kinds of installation with one program; own companies and companies of CPAs; who opens a company; the one holder who may reset, archive or
delete it, asked again at every step; a CPA beside the owner; the administrator, who reads a company of a CPA only with an open permission of that
CPA; a tool takes only the parameters it names. Every company that exists becomes an own company without a mark, and its owner its holder. The
kind of the installation is set by an operator command, never here. Not reversed once people or rights of this version are recorded."""
from pathlib import Path

from django.db import migrations

BASE = (Path(__file__).resolve().parent.parent / "sql" / "rights_base.sql").read_text(encoding="utf-8")
PEOPLE = (Path(__file__).resolve().parent.parent / "sql" / "rights_people.sql").read_text(encoding="utf-8")
OUT = (Path(__file__).resolve().parent.parent / "sql" / "rights_out.sql").read_text(encoding="utf-8")
MOVE = (Path(__file__).resolve().parent.parent / "sql" / "rights_move.sql").read_text(encoding="utf-8")
REVERSE = (Path(__file__).resolve().parent.parent / "sql" / "rights_reverse.sql").read_text(encoding="utf-8")


class Migration(migrations.Migration):
    dependencies = [("banking", "0051_pages"), ("tenancy", "0016_four_roles")]
    operations = [migrations.RunSQL(sql=[BASE, PEOPLE, OUT, MOVE], reverse_sql=[REVERSE])]
