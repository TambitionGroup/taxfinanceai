"""Operator CLI (H-2 §10): the manifest of the Owner's independent backup. Hashes every file in the backup folder
on the Owner's computer (SHA-256, read locally) and lists the verified sources of the company whose proven
SHA-256 it found. File names are not written into the manifest."""
import datetime
import hashlib
import json
from pathlib import Path

from django.core.management.base import BaseCommand, CommandError

from tenancy.operator import op_result, operator_alias


def sha256_file(path):
    h = hashlib.sha256()
    with open(path, "rb") as fh:
        for chunk in iter(lambda: fh.read(1024 * 1024), b""):
            h.update(chunk)
    return h.hexdigest()


class Command(BaseCommand):
    help = "Hash a local backup folder into a backup manifest for the company (Operator CLI)."

    def add_arguments(self, parser):
        parser.add_argument("--company", required=True)
        parser.add_argument("--dir", required=True)
        parser.add_argument("--out", required=True)

    def handle(self, *args, **opts):
        root = Path(opts["dir"])
        if not root.is_dir():
            raise CommandError("E-INPUT-DIR")
        found = {sha256_file(p) for p in sorted(root.rglob("*")) if p.is_file() and not p.is_symlink()}
        payload = json.dumps({"company_id": opts["company"]})
        known = op_result(operator_alias(), lambda c: c.execute("SELECT tfai_op_backup_hashes(%s::jsonb)", [payload]))
        entries = [{"source_id": s["source_id"], "sha256": s["sha256"]} for s in known if s["sha256"] in found]
        manifest = {"company_id": opts["company"], "generated_at": datetime.datetime.now(datetime.timezone.utc).isoformat(),
                    "files_hashed": len(found), "entries": entries}
        Path(opts["out"]).write_text(json.dumps(manifest, indent=1, sort_keys=True), encoding="utf-8")
        self.stdout.write(f"BACKUP_MANIFEST entries={len(entries)} verified_sources={len(known)} files={len(found)}")
